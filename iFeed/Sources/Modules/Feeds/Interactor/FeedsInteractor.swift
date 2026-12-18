//
//  FeedsInteractor.swift
//  iFeed
//
//  Created by Evgeny Karkan on 30.04.2026.
//  Copyright © 2026 Evgeny Karkan. All rights reserved.
//

import Foundation
import CoreData.NSManagedObjectID

private enum Constants {
    static let recentSearchesKey = "com.ifeed.recentSearches"
    static let maxRecentSearches = 10
    /// Cap on simultaneous feed parses during a refresh-all or an OPML import.
    /// Keeps a large library from opening dozens of network requests at once
    /// while still parallelising enough to be much faster than a sequential run.
    static let maxConcurrentRefreshes = 6
}

@MainActor
final class FeedsInteractor {
    // MARK: - Properties
    private let parser: any ParserProtocol
    private let storage: any StorageProtocol
    private let localSearchService: any Searchable
    private let exploreFeedsService: any ExploreFeedsServiceProtocol
    private let folderManager: any FeedFolderManaging
    private let keyedStorage: any KeyedStorageProtocol
    private let opmlParser: any OPMLParsing

    private var parsingCompletion: ((Result<Feed, any Error>) -> Void)?
    private var parsingURL: String?

    // MARK: - Init
    init(parser: any ParserProtocol,
         storage: any StorageProtocol,
         localSearchService: any Searchable,
         exploreFeedsService: any ExploreFeedsServiceProtocol,
         folderManager: any FeedFolderManaging,
         keyedStorage: any KeyedStorageProtocol,
         opmlParser: any OPMLParsing) {
        self.parser = parser
        self.storage = storage
        self.localSearchService = localSearchService
        self.exploreFeedsService = exploreFeedsService
        self.folderManager = folderManager
        self.keyedStorage = keyedStorage
        self.opmlParser = opmlParser
    }
}

// MARK: - FeedsInteractorProtocol
extension FeedsInteractor: FeedsInteractorProtocol {

    func getAllFeeds() -> [Feed] {
        return storage.loadFeeds()
    }

    func performWhenStorageReady(_ completion: @escaping @Sendable () -> Void) {
        storage.performWhenStoreReady(completion)
    }

    func checkIfFeedIsAlreadySaved(with url: String) -> Bool {
        return storage.containsFeed(withRSSURL: url)
    }

    func startParsingFeed(_ url: String, completion: @escaping (Result<Feed, any Error>) -> Void) {
        enum ParsingError: Error {
            case invalidURL
        }

        guard !url.isEmpty, url.isValidURL, let feedURL = URL(string: url) else {
            completion(.failure(ParsingError.invalidURL))
            return
        }

        parsingCompletion = completion
        parsingURL = url

        parser.setDelegate(self)
        parser.beginParsingURL(feedURL)
    }

    func parseOPML(_ data: Data) -> [String] {
        return opmlParser.feedURLs(from: data)
    }

    func refreshAllFeeds() async {
        /// Snapshot the (Sendable) URL + object-ID pairs on the main actor before
        /// fanning out — `Feed` managed objects must not cross task boundaries.
        let targets: [(url: URL, id: NSManagedObjectID)] = storage.loadFeeds().compactMap { feed in
            guard feed.rssURL.isValidURL, let url = URL(string: feed.rssURL) else {
                return nil
            }
            return (url, feed.objectID)
        }

        /// Each child parses its feed off the main thread (the parser fetches and
        /// parses on background queues) and merges new items via storage's
        /// background writer, so the refresh runs in parallel.
        let changedFeedsCount = await countSuccesses(of: targets) { [weak self] target in
            return await self?.refreshFeed(url: target.url, id: target.id) ?? false
        }

        /// Re-indexing fetches every title and rebuilds the whole fuzzy index, so
        /// it is requested only when at least one feed really gained items — a
        /// refresh that found nothing new keeps the current index.
        if changedFeedsCount > 0 {
            localSearchService.markIndexDirty()
        }
    }

    func importFeeds(from urls: [String]) async -> Int {
        let targets: [(urlString: String, url: URL)] = urls.compactMap { urlString in
            guard urlString.isValidURL, let url = URL(string: urlString) else {
                return nil
            }
            return (urlString, url)
        }

        /// Uses the stateless `parse(_:)` instead of `startParsingFeed`: the
        /// delegate-based API supports only one parse at a time, which forced the
        /// import into a sequential loop (100 feeds = 100 downloads in a row under
        /// a modal spinner).
        let addedCount = await countSuccesses(of: targets) { [weak self] target in
            return await self?.importFeed(urlString: target.urlString, url: target.url) ?? false
        }

        if addedCount > 0 {
            localSearchService.markIndexDirty()
        }
        return addedCount
    }

    func storageSize() async -> Int64 {
        return await storage.storageSizeBytes()
    }

    func deleteAllData() async {
        try? await storage.clearAllData()

        /// The corpus is now empty — the search index must be rebuilt before the
        /// next query.
        localSearchService.markIndexDirty()
    }

    /// Parses a single feed and merges its items, awaiting the background save.
    /// Failures (network, malformed feed) are swallowed: one bad feed must not
    /// abort the rest of a refresh-all.
    ///
    /// - Returns: `true` when the merge inserted at least one new item.
    private func refreshFeed(url: URL, id: NSManagedObjectID) async -> Bool {
        guard case .success(let data) = await parser.parse(url) else {
            return false
        }

        let insertedCount = await withCheckedContinuation { (continuation: CheckedContinuation<Int, Never>) in
            storage.refreshFeedItems(with: data.items, forFeedWith: id) { insertedCount in
                continuation.resume(returning: insertedCount)
            }
        }
        return insertedCount > 0
    }

    /// Parses one OPML entry and stores it as a new feed.
    ///
    /// - Returns: `true` when the feed was parsed and saved.
    private func importFeed(urlString: String, url: URL) async -> Bool {
        guard case .success(let data) = await parser.parse(url) else {
            return false
        }

        let feedID = await withCheckedContinuation { (continuation: CheckedContinuation<NSManagedObjectID?, Never>) in
            storage.importFeed(data, rssURL: urlString) { feedID in
                continuation.resume(returning: feedID)
            }
        }
        return feedID != nil
    }

    /// Runs `operation` for every target with at most `maxConcurrentRefreshes`
    /// in flight, starting the next one as each finishes, and returns how many
    /// operations reported `true`.
    ///
    /// A plain `for target in targets { group.addTask … }` would start every
    /// download at once — a large library would open dozens of connections and
    /// compete for bandwidth, so each feed would take longer to arrive.
    private func countSuccesses<Target: Sendable>(
        of targets: [Target],
        operation: @escaping @MainActor @Sendable (Target) async -> Bool
    ) async -> Int {
        guard !targets.isEmpty else {
            return 0
        }

        return await withTaskGroup(of: Bool.self) { group in
            let limit = min(Constants.maxConcurrentRefreshes, targets.count)
            var next = 0
            var successCount = 0

            for _ in 0..<limit {
                let target = targets[next]
                next += 1
                group.addTask {
                    return await operation(target)
                }
            }

            while let didSucceed = await group.next() {
                if didSucceed {
                    successCount += 1
                }

                guard next < targets.count else {
                    continue
                }
                let target = targets[next]
                next += 1
                group.addTask {
                    return await operation(target)
                }
            }
            return successCount
        }
    }

    func fillSearchMatchingEngine() async {
        await localSearchService.fillMatchingEngine()
    }

    func performSearch(by searchTerm: String) async -> [FeedItem]? {
        return await localSearchService.search(for: searchTerm)
    }

    // MARK: - Recent searches
    func recentSearches() -> [String] {
        return keyedStorage.stringArray(forKey: Constants.recentSearchesKey) ?? []
    }

    func saveRecentSearch(_ query: String) {
        var searches = recentSearches()
        searches.removeAll { $0 == query }
        searches.append(query)

        if searches.count > Constants.maxRecentSearches {
            searches.removeFirst()
        }
        keyedStorage.set(searches, forKey: Constants.recentSearchesKey)
    }

    func clearRecentSearches() {
        keyedStorage.removeObject(forKey: Constants.recentSearchesKey)
    }

    func exploreFeeds(on webSite: String,
                      completion: @escaping ExploreFeedsServiceResultCompletion) {
        exploreFeedsService.searchFeeds(on: webSite, completion: completion)
    }

    func feedForIndexPath(_ indexPath: IndexPath) -> Feed? {
        return storage.feed(at: indexPath)
    }

    func unreadCountsByFeed() -> [NSManagedObjectID: Int] {
        return storage.unreadCountsByFeed()
    }

    func itemCount(for feed: Feed) -> Int {
        return storage.itemCount(for: feed)
    }

    func saveContext() throws {
        storage.saveChanges()
    }

    func deleteFeed(_ feed: Feed) {
        folderManager.removeFeed(url: feed.rssURL)
        storage.delete(feed)
        try? saveContext()

        /// The corpus shrank — the search index must be rebuilt before the next query.
        localSearchService.markIndexDirty()
    }

    // MARK: - Folder operations
    func getAllFolders() -> [FeedFolder] {
        return folderManager.loadFolders()
    }

    @discardableResult
    func createFolder(name: String, feedURLs: [String]) -> FeedFolder {
        return folderManager.createFolder(name: name, feedURLs: feedURLs)
    }

    func addFeedToFolder(url: String, folderId: UUID) {
        folderManager.addFeed(url: url, toFolderWithId: folderId)
    }

    func removeFeedFromFolder(url: String) {
        folderManager.removeFeed(url: url)
    }

    func toggleFolderExpanded(id: UUID) {
        folderManager.toggleExpanded(folderId: id)
    }

    func cleanupFolders(existingFeedURLs: Set<String>) {
        /// An unavailable store makes `loadFeeds()` return `[]`, which would look
        /// like "every feed was deleted" and permanently strip all folders.
        /// Folder membership lives in UserDefaults, outside Core Data, so it must
        /// only be pruned against a feed list that was really read from the store.
        guard storage.isReady() else {
            return
        }
        folderManager.cleanupDeletedFeeds(existingURLs: existingFeedURLs)
    }
}

// MARK: - ParserDelegateProtocol
extension FeedsInteractor: ParserDelegateProtocol {

    /// Hands the parsed data to storage, which creates and saves the feed with
    /// all its items on a background context — large imports no longer stall
    /// the main thread. The completion fires back on the main actor.
    func didEndParsingFeed(with data: ParsedFeedData) {
        /// Nobody is waiting for the result (e.g. the parse was cancelled) — skip the import.
        /// The URL is unwrapped here rather than defaulted: `rssURL` is the feed's
        /// identity, and persisting a feed with an empty URL would silently break
        /// refresh, duplicate detection, and folder membership. If the invariant
        /// "completion and URL are set together" ever breaks, fail loudly instead.
        guard parsingCompletion != nil, let rssURL = parsingURL else {
            parsingCompletion?(.failure(StorageError.feedCreationFailed))
            parsingCompletion = nil
            parsingURL = nil
            return
        }

        storage.importFeed(data, rssURL: rssURL) { [weak self] feedID in
            /// Storage contractually delivers this callback on the main actor
            /// (see `StorageProtocol.importFeed`).
            MainActor.assumeIsolated {
                guard let self else {
                    return
                }

                if let feedID, let feed = self.storage.loadFeed(withID: feedID) {
                    /// The corpus changed — the search index must be rebuilt before the next query.
                    self.localSearchService.markIndexDirty()
                    self.parsingCompletion?(.success(feed))
                } else {
                    self.parsingCompletion?(.failure(StorageError.feedCreationFailed))
                }
                self.parsingCompletion = nil
                self.parsingURL = nil
            }
        }
    }

    func didFailParsingFeed(with error: any Error) {
        parsingCompletion?(.failure(error))
        parsingCompletion = nil
        parsingURL = nil
    }

    func didCancelParsingFeed() {
        parsingCompletion = nil
        parsingURL = nil
    }
}
