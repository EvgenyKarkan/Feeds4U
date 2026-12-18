//
//  Parser.swift
//  iFeed
//
//  Created by Evgeny Karkan on 8/16/15.
//  Copyright (c) 2015 Evgeny Karkan. All rights reserved.
//

import FeedKit
import Foundation
import Dispatch
#if DEBUG
import Mocking
#endif

// MARK: - ParserDelegateProtocol
/// Delegate notified of feed parsing lifecycle events on the main actor.
#if DEBUG
@Mocked(compilationCondition: .debug)
#endif
@MainActor
protocol ParserDelegateProtocol: AnyObject {
    /// Called synchronously before parsing begins.
    func didStartParsingFeed()
    /// Called on the main actor when the feed has been successfully parsed.
    func didEndParsingFeed(with data: ParsedFeedData)
    /// Called on the main actor when parsing fails.
    func didFailParsingFeed(with error: any Error)
    /// Called on the main actor when parsing is cancelled.
    func didCancelParsingFeed()
}

extension ParserDelegateProtocol {
    func didStartParsingFeed() {}
    func didCancelParsingFeed() {}
}

// MARK: - ParserProtocol
/// Public interface for triggering feed parsing and assigning a delegate.
#if DEBUG
@Mocked(compilationCondition: .debug)
#endif
@MainActor
protocol ParserProtocol {
    /// Starts asynchronous parsing of the feed at the given URL.
    func beginParsingURL(_ url: URL)
    /// Assigns the delegate that receives parsing callbacks.
    func setDelegate(_ delegate: any ParserDelegateProtocol)
    /// Cancels any in-flight parsing operation.
    func cancelParsing()

    /// Parses the feed at `url` once and returns the result, **without touching**
    /// the shared delegate / active-task state used by ``beginParsingURL(_:)``.
    ///
    /// Each call owns its own continuation box and FeedKit parser, so many calls
    /// can run concurrently — e.g. a "refresh all feeds" fan-out via a task group.
    /// Returns `.failure` (with `CancellationError`) if the surrounding task is
    /// cancelled before FeedKit delivers a result.
    func parse(_ url: URL) async -> Result<ParsedFeedData, any Error>
}

// MARK: - FeedParsing
/// Abstraction over `FeedKit.FeedParser` to enable dependency injection and testing.
#if DEBUG
@Mocked(compilationCondition: .debug)
#endif
protocol FeedParsing {
    /// Parses the feed asynchronously on the given queue and delivers the result via closure.
    func parseAsync(queue: DispatchQueue, result: @escaping (Result<FeedKit.Feed, FeedKit.ParserError>) -> Void)
}

extension FeedParser: FeedParsing {}

/// Factory closure that creates a ``FeedParsing`` instance for downloaded feed bytes.
///
/// The parser is created from `Data`, not from a URL: downloading is done by the
/// injected ``FeedFetching`` (see ``FeedFetcher`` for why FeedKit's own URL
/// download is not used).
typealias FeedParserFactory = @Sendable (Data) -> any FeedParsing

// MARK: - Parser class
/// RSS/Atom/JSON feed parser that wraps `FeedKit` and delivers results via ``ParserDelegateProtocol``.
///
/// The document is downloaded by an injected ``FeedFetching`` (cancellable, short timeouts, HTTP status
/// checked), then parsed on a global concurrent queue; results are dispatched back to the main actor.
/// This class is isolated to the `@MainActor` to ensure thread-safe delegate access and task management.
/// A ``FeedParserFactory`` closure (injectable for testing) creates the underlying ``FeedParsing`` instance
/// for each downloaded document.
@MainActor
final class Parser {
    // MARK: - Properties
    /// Global concurrent queue for parsing.
    /// Allows multiple feeds to parse in parallel,
    /// leveraging modern multi-core performance while avoiding UI thread blocking.
    private static let parsingQueue = DispatchQueue.global(qos: .userInitiated)

    private let fetcher: any FeedFetching
    private let parserFactory: FeedParserFactory
    private let continuationBoxFactory: ParseContinuationBoxFactory

    /// Versioning token for the active task.
    /// Prevents a race condition where a cancelled task could accidentally nil out
    /// a newly started task's reference, losing the ability to cancel the new one.
    private var taskVersion: Int = 0
    private var activeTask: Task<Void, Never>?

    /// Parser does not own its delegate — prevents retain cycles with the owning Interactor.
    private(set) weak var delegate: (any ParserDelegateProtocol)?

    // MARK: - Init
    /// `fetcher` downloads the feed document. It has no default on purpose: a
    /// default real fetcher would let a test that forgets to inject a mock hit
    /// the network. `DIContainer` wires the production ``FeedFetcher``.
    ///
    /// `parserFactory` is a stored closure: (Data) -> FeedParsing.
    /// Each parse attempt invokes this closure with the downloaded bytes to produce a fresh parser.
    ///
    /// The `= { FeedParser(data: $0) }` part is a default argument — if no closure is provided,
    /// Swift uses this one automatically. `$0` is shorthand for the closure's first parameter (the data).
    /// So `Parser(fetcher: fetcher)` in production is equivalent to
    /// `Parser(fetcher: fetcher, parserFactory: { data in FeedParser(data: data) })`.
    ///
    /// `continuationBoxFactory` follows the same pattern for the continuation box —
    /// a fresh box per parse attempt, since a box is single-use (resume-once).
    ///
    /// Tests pass their own closures — `Parser(fetcher: fetcherMock, parserFactory: { _ in mock })` or
    /// `Parser(fetcher: fetcherMock, continuationBoxFactory: { boxMock })` — to inject mocks instead.
    init(fetcher: any FeedFetching,
         parserFactory: @escaping FeedParserFactory = { return FeedParser(data: $0) },
         continuationBoxFactory: @escaping ParseContinuationBoxFactory = { return ParseContinuationBox() }) {
        self.fetcher = fetcher
        self.parserFactory = parserFactory
        self.continuationBoxFactory = continuationBoxFactory
    }

    /// Automatic cleanup on deinit.
    /// Ensures that if the `Parser` (and its owning Interactor/Module) is dismissed,
    /// all background work and network requests are immediately stopped to save battery and CPU —
    /// cancelling the task cancels the `URLSession` download in ``FeedFetcher``.
    deinit {
        activeTask?.cancel()
    }
}

// MARK: - Public API, ParserProtocol
extension Parser: ParserProtocol {

    func beginParsingURL(_ url: URL) {
        // 1. Cancel any previous request for this parser instance
        cancelParsing()

        // 2. Notify start on main actor
        delegate?.didStartParsingFeed()

        // 3. Increment version to uniquely identify this specific parse attempt
        taskVersion += 1
        let currentVersion = taskVersion
        let factory = parserFactory

        // 4. Create a new managed task.
        //
        // The injected box owns the parse continuation so it is resumed exactly
        // once — either by the parser callback or, when the task is cancelled
        // while the callback never fires (inert parser), by the cancellation
        // handler. This guarantees the continuation can never leak and a
        // cancelled parse always unblocks immediately.
        let box = continuationBoxFactory()
        let fetcher = fetcher
        activeTask = Task { [weak self] in
            let result = await Self.fetchAndParse(url, fetcher: fetcher, parserFactory: factory, box: box)

            // 5. Check for cancellation before delivering results.
            // `result == nil` means the cancellation handler resumed the bridge.
            guard let result, !Task.isCancelled else {
                self?.handleCompletion(version: currentVersion, wasCancelled: true)
                return
            }

            // 6. Deliver results on MainActor
            switch result {
            case .success(let data):
                self?.delegate?.didEndParsingFeed(with: data)
            case .failure(let error):
                self?.delegate?.didFailParsingFeed(with: error)
            }

            self?.handleCompletion(version: currentVersion, wasCancelled: false)
        }
    }

    func setDelegate(_ delegate: any ParserDelegateProtocol) {
        self.delegate = delegate
    }

    func cancelParsing() {
        activeTask?.cancel()
        activeTask = nil
    }

    /// Stateless, reentrant parse. Mirrors the continuation-box bridge used by
    /// ``beginParsingURL(_:)`` but keeps everything in locals — no `activeTask`,
    /// `taskVersion` or `delegate` is read or written — so concurrent invocations
    /// never interfere. The box is resumed exactly once: by FeedKit's callback or,
    /// on cancellation, by the cancellation handler.
    func parse(_ url: URL) async -> Result<ParsedFeedData, any Error> {
        let result = await Self.fetchAndParse(
            url,
            fetcher: fetcher,
            parserFactory: parserFactory,
            box: continuationBoxFactory()
        )
        return result ?? .failure(CancellationError())
    }
}

// MARK: - Private
private extension Parser {

    /// Downloads and parses one feed; shared by ``beginParsingURL(_:)`` and ``parse(_:)``.
    ///
    /// - Returns: The parse result, or `nil` when the task was cancelled — during
    ///   the download (the request is cancelled with the task) or while FeedKit
    ///   was parsing (the cancellation handler resumes `box` with `nil`).
    static func fetchAndParse(_ url: URL,
                              fetcher: any FeedFetching,
                              parserFactory: @escaping FeedParserFactory,
                              box: any ParseContinuationBoxing) async -> Result<ParsedFeedData, any Error>? {
        let data: Data
        do {
            data = try await fetcher.data(from: url)
        } catch {
            /// A cancelled download throws `CancellationError` or
            /// `URLError(.cancelled)`; both mean "cancelled", not "failed".
            return Task.isCancelled ? nil : .failure(error)
        }

        guard !Task.isCancelled else {
            return nil
        }

        // Bridge FeedKit's closure-based API to a Sendable result.
        // FeedKit parses on the global concurrent queue.
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                box.store(continuation)

                let parser = parserFactory(data)
                parser.parseAsync(queue: Self.parsingQueue) { parserResult in
                    switch parserResult {
                    case .success(let feed):
                        box.resume(returning: .success(ParsedFeedData(parsedFeed: feed)))
                    case .failure(let error):
                        box.resume(returning: .failure(error))
                    }
                }
            }
        } onCancel: {
            /// A `nil` result marks cancellation.
            box.resume(returning: nil)
        }
    }
    /// Atomic completion handler.
    /// Safely cleans up the `activeTask` reference only if it still belongs to this
    /// specific parse version, ensuring we don't nil out a newer Task started in the meantime.
    ///
    /// `didCancelParsingFeed` is version-gated for the same reason: when a parse is
    /// cancelled *because a newer one superseded it* on this parser, the delegate's
    /// state already belongs to the new parse — delivering the stale cancel callback
    /// would wipe the new parse's pending completion (stuck spinner). The callback
    /// is delivered only for a direct `cancelParsing()`/`deinit` with no successor.
    func handleCompletion(version: Int, wasCancelled: Bool) {
        guard taskVersion == version else {
            return
        }

        if wasCancelled {
            delegate?.didCancelParsingFeed()
        }

        activeTask = nil
    }
}
