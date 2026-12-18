//
//  FeedFetcher.swift
//  iFeed
//
//  Created by Evgeny Karkan on 21.11.2026.
//  Copyright © 2026 Evgeny Karkan. All rights reserved.
//

import Foundation
#if DEBUG
import Mocking
#endif

// MARK: - FeedFetching

/// Downloads the raw bytes of a feed document.
///
/// Abstracted behind a protocol so ``Parser`` receives the network layer as an
/// injected dependency and tests never touch the network.
#if DEBUG
@Mocked(compilationCondition: .debug)
#endif
protocol FeedFetching: Sendable {
    /// Downloads the document at `url`.
    ///
    /// Honours task cancellation: cancelling the calling task stops the request.
    ///
    /// - Throws: `CancellationError`/`URLError(.cancelled)` when cancelled,
    ///   ``FeedFetcher/FetchError/httpStatus(_:)`` for a non-2xx HTTP response,
    ///   or the underlying `URLError` for network failures and timeouts.
    func data(from url: URL) async throws -> Data
}

// MARK: - FeedFetcher

/// Production ``FeedFetching`` implementation backed by `URLSession`.
///
/// Replaces FeedKit's built-in `FeedParser(URL:)` download, which uses the
/// synchronous `Data(contentsOf:)`. That call:
/// - blocks a GCD thread for the whole download,
/// - cannot be cancelled (cancelling the Swift task only stopped *waiting*, the
///   download itself kept running to the end),
/// - always uses the system 60-second timeout — one dead host kept a
///   refresh-all, and the list it locks, busy for a full minute,
/// - ignores the HTTP status, so an HTML error page was handed to the parser and
///   surfaced as a confusing parse error.
final class FeedFetcher: FeedFetching {

    /// Errors produced by the fetcher itself (network errors pass through).
    enum FetchError: LocalizedError, Equatable {
        /// The server answered with a non-2xx status code.
        case httpStatus(Int)

        /// A message that tells the user what the status means for them: a
        /// missing feed, a closed feed and a broken server need different actions
        /// (fix the URL, give up, try later). Other codes keep the generic text.
        var errorDescription: String? {
            switch self {
            case .httpStatus(let statusCode):
                return String.localized(key: Self.localizationKey(for: statusCode))
            }
        }

        private static func localizationKey(for statusCode: Int) -> String {
            switch statusCode {
            case 404, 410:
                return LocalizableKeys.Errors.feedNotFound
            case 401, 403:
                return LocalizableKeys.Errors.feedAccessDenied
            case 500..<600:
                return LocalizableKeys.Errors.feedServerError
            default:
                return LocalizableKeys.Errors.unreadableFeed
            }
        }
    }

    // MARK: - Properties

    /// Maximum idle time between two packets of one request.
    static let requestTimeout: TimeInterval = 15

    /// Hard upper bound for one whole download, however slowly it trickles in.
    ///
    /// Generous on purpose: a dead host is already cut off by
    /// ``requestTimeout``, so this limit only stops a download that is still
    /// receiving data. Large feeds (podcasts with full show notes, several MB)
    /// on a slow mobile network need more than 30 seconds.
    static let resourceTimeout: TimeInterval = 120

    private let session: URLSession

    // MARK: - Init

    /// - Parameter session: Injectable for tests. Defaults to ``makeDefaultSession()``.
    init(session: URLSession = FeedFetcher.makeDefaultSession()) {
        self.session = session
    }

    /// Ephemeral session with the short feed timeouts.
    ///
    /// `waitsForConnectivity` stays `false`: with it enabled, an offline request
    /// waits for the resource timeout instead of failing at once, and the user
    /// sees a spinner that never ends.
    static func makeDefaultSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = resourceTimeout
        configuration.waitsForConnectivity = false
        /// Every refresh must see the server's current document — a cached copy
        /// would make pull-to-refresh report "nothing new" while new articles exist.
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }

    // MARK: - FeedFetching

    func data(from url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)

        /// Non-HTTP responses (e.g. `file://` in tests) have no status to check.
        if let httpResponse = response as? HTTPURLResponse,
           !(200..<300).contains(httpResponse.statusCode) {
            throw FetchError.httpStatus(httpResponse.statusCode)
        }
        return data
    }
}
