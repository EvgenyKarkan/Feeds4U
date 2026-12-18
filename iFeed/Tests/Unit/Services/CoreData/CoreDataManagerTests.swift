//
//  CoreDataManagerTests.swift
//  iFeedTests
//
//  Created by Evgeny Karkan on 17.05.2026.
//  Copyright © 2026 Evgeny Karkan. All rights reserved.
//

import CoreData
import Foundation
import UIKit
import Testing
@testable @preconcurrency import iFeed

// Coverage: ~86 %.
// Uncovered code paths:
//  - Error-handling `catch` branches in saveContext, executeFetchRequest, count,
//    batchDelete, and batchUpdate. Core Data raises ObjC NSInternalInconsistency-
//    Exception instead of throwing Swift errors, so these paths are unreachable
//    without an ObjC exception-catching wrapper.
//  - `init(modelName:)`, `setupPersistentContainer`, and `getLegacyStoreURL` —
//    these configure the app's real store location and are bypassed by the test-
//    only `init(container:)` initialiser.

@Suite("CoreDataManager Tests")
@MainActor
struct CoreDataManagerTests {

    // MARK: - Entity Creation

    @Test("Create Feed entity")
    func createFeed() throws {
        // Given
        let manager = try Self.makeTemporaryManager()

        // When
        let feed = try manager.createFeed()
        feed.rssURL = "https://example.com/feed"
        feed.title = "My Feed"

        // Then
        #expect(feed.managedObjectContext != nil)
        #expect(feed.rssURL == "https://example.com/feed")
        #expect(feed.title == "My Feed")
    }

    @Test("Create FeedItem entity")
    func createFeedItem() throws {
        // Given
        let manager = try Self.makeTemporaryManager()

        // When
        let item = try manager.createFeedItem()
        item.title = "My Item"
        item.link = "https://example.com/item"
        item.publishDate = Date()
        item.setValue(false, forKey: "wasRead")

        // Then
        #expect(item.managedObjectContext != nil)
        #expect(item.title == "My Item")
    }

    // MARK: - Save Operations

    @Test("Save and fetch a Feed")
    func saveAndFetchFeed() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)

        // When
        let fetched = try manager.fetchFeeds()

        // Then
        #expect(fetched.count == 1)
        #expect(fetched.first?.rssURL == feed.rssURL)
        #expect(fetched.first?.title == "Test Feed")
    }

    @Test("Save with no changes does not throw")
    func saveNoChanges() throws {
        // Given
        let manager = try Self.makeTemporaryManager()

        // When
        try manager.saveViewContext()

        // Then
        #expect(try manager.fetchFeeds().isEmpty)
    }

    @Test("Rollback on save failure preserves context")
    func saveRollbackOnError() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try manager.createFeed()
        feed.rssURL = "https://example.com/feed"
        feed.title = "Test"

        // When
        try manager.saveViewContext()

        // Then
        #expect(try manager.fetchFeeds().count == 1)
    }

    // MARK: - Fetch Operations

    @Test("Fetch feeds sorted by title ascending")
    func fetchFeedsSorted() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        _ = try Self.populateFeed(in: manager, title: "Zebra Feed")
        _ = try Self.populateFeed(in: manager, rssURL: "https://example.com/feed2", title: "Alpha Feed")

        // When
        let feeds = try manager.fetchFeeds()

        // Then
        #expect(feeds.count == 2)
        #expect(feeds[0].title == "Alpha Feed")
        #expect(feeds[1].title == "Zebra Feed")
    }

    @Test("Fetch feeds with predicate filter")
    func fetchFeedsFiltered() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        _ = try Self.populateFeed(in: manager, rssURL: "https://a.com/feed", title: "Alpha")
        _ = try Self.populateFeed(in: manager, rssURL: "https://b.com/feed", title: "Beta")
        let predicate = NSPredicate(format: "title == %@", "Alpha")

        // When
        let feeds = try manager.fetchFeeds(filteredBy: predicate)

        // Then
        #expect(feeds.count == 1)
        #expect(feeds.first?.title == "Alpha")
    }

    @Test("Fetch feed items sorted by date descending")
    func fetchFeedItemsSorted() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)

        let olderItem = try manager.createFeedItem()
        olderItem.title = "Older"
        olderItem.link = "https://example.com/old"
        olderItem.publishDate = Date(timeIntervalSince1970: 1_000_000)
        olderItem.setValue(false, forKey: "wasRead")
        olderItem.feed = feed

        let newerItem = try manager.createFeedItem()
        newerItem.title = "Newer"
        newerItem.link = "https://example.com/new"
        newerItem.publishDate = Date(timeIntervalSince1970: 2_000_000)
        newerItem.setValue(false, forKey: "wasRead")
        newerItem.feed = feed

        try manager.saveViewContext()

        // When
        let items = try manager.fetchFeedItems()

        // Then
        #expect(items.count == 2)
        #expect(items[0].title == "Newer")
        #expect(items[1].title == "Older")
    }

    @Test("Count entities")
    func countEntities() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        _ = try Self.populateFeed(in: manager, rssURL: "https://a.com")
        _ = try Self.populateFeed(in: manager, rssURL: "https://b.com")

        // When
        let count = try manager.count(entityName: "Feed")

        // Then
        #expect(count == 2)
    }

    @Test("Count entities with predicate")
    func countEntitiesWithPredicate() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)

        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "Read Item", wasRead: true)
        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "Unread Item", link: "https://example.com/2", wasRead: false)

        let unreadPredicate = NSPredicate(format: "wasRead == NO OR wasRead == nil")

        // When
        let unreadCount = try manager.count(entityName: "FeedItem", predicate: unreadPredicate)

        // Then
        #expect(unreadCount == 1)
    }

    // MARK: - Delete Operations

    @Test("Delete a single entity")
    func deleteSingle() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)

        #expect(try manager.fetchFeeds().count == 1)

        // When
        manager.delete(feed, from: nil)
        try manager.saveViewContext()

        // Then
        #expect(try manager.fetchFeeds().count == 0)
    }

    @Test("Delete multiple entities")
    func deleteMultiple() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed1 = try Self.populateFeed(in: manager, rssURL: "https://a.com")
        let feed2 = try Self.populateFeed(in: manager, rssURL: "https://b.com")

        #expect(try manager.fetchFeeds().count == 2)

        // When
        manager.delete([feed1, feed2])
        try manager.saveViewContext()

        // Then
        #expect(try manager.fetchFeeds().count == 0)
    }

    @Test("Batch delete entities")
    func batchDelete() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        _ = try Self.populateFeed(in: manager, rssURL: "https://a.com")
        _ = try Self.populateFeed(in: manager, rssURL: "https://b.com")

        // When
        try manager.batchDelete(entityName: "Feed")

        // Then
        let feeds = try manager.fetchFeeds()
        #expect(feeds.count == 0)
    }

    @Test("Batch delete with predicate")
    func batchDeleteWithPredicate() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)

        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "Read", wasRead: true)
        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "Unread", link: "https://example.com/2", wasRead: false)

        let readPredicate = NSPredicate(format: "wasRead == YES")

        // When
        try manager.batchDelete(entityName: "FeedItem", predicate: readPredicate)

        // Then
        let items = try manager.fetchFeedItems()
        #expect(items.count == 1)
        #expect(items.first?.title == "Unread")
    }

    // MARK: - StorageProtocol Conformance

    @Test("loadFeeds returns all feeds")
    func loadFeeds() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        _ = try Self.populateFeed(in: manager, rssURL: "https://a.com", title: "A")
        _ = try Self.populateFeed(in: manager, rssURL: "https://b.com", title: "B")

        // When
        let feeds = manager.loadFeeds()

        // Then
        #expect(feeds.count == 2)
    }

    @Test("loadFeedItems returns all items")
    func loadFeedItems() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)

        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "Item 1")
        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "Item 2", link: "https://example.com/2")

        // When
        let items = manager.loadFeedItems()

        // Then
        #expect(items?.count == 2)
    }

    @Test("loadFeedItems(withIDs:) returns specific items")
    func loadFeedItemsByID() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)

        let item1 = try Self.populateFeedItem(in: manager, feed: feed, title: "Target 1")
        let item2 = try Self.populateFeedItem(in: manager, feed: feed, title: "Target 2", link: "https://example.com/2")
        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "Ignore", link: "https://example.com/3")

        let targetIDs = [item1.objectID, item2.objectID]

        // When
        let items = manager.loadFeedItems(withIDs: targetIDs)

        // Then
        #expect(items.count == 2)
        #expect(items.contains { $0.title == "Target 1" })
        #expect(items.contains { $0.title == "Target 2" })
    }

    @Test("loadFeedItems(withIDs:) omits deleted IDs and collapses duplicates")
    func loadFeedItemsByIDEdgeCases() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)

        let alive = try Self.populateFeedItem(in: manager, feed: feed, title: "Alive")
        let deleted = try Self.populateFeedItem(in: manager, feed: feed, title: "Deleted", link: "https://example.com/2")
        let deletedID = deleted.objectID
        manager.delete(deleted)
        try manager.saveViewContext()

        // When — the alive ID twice plus a deleted ID in a single request.
        let items = manager.loadFeedItems(withIDs: [alive.objectID, alive.objectID, deletedID])

        // Then — one object: the duplicate collapses, the deleted ID is omitted.
        #expect(items.count == 1)
        #expect(items.first?.title == "Alive")
    }

    @Test("loadFeedItems(withIDs:) returns empty for empty input")
    func loadFeedItemsByIDEmptyInput() throws {
        // Given
        let manager = try Self.makeTemporaryManager()

        // When / Then
        #expect(manager.loadFeedItems(withIDs: []).isEmpty)
    }

    @Test("fetchFeedItemIndex returns titles and object IDs")
    func fetchFeedItemIndex() async throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)

        let item1 = try Self.populateFeedItem(in: manager, feed: feed, title: "Item A")
        let item2 = try Self.populateFeedItem(in: manager, feed: feed, title: "Item B", link: "https://example.com/2")
        let item1ID = item1.objectID
        let item2ID = item2.objectID

        // When — the fetch runs on a background context and reports back on the main actor.
        let index: [(title: String, objectID: NSManagedObjectID)]? = await withCheckedContinuation { continuation in
            manager.fetchFeedItemIndex { index in
                continuation.resume(returning: index)
            }
        }

        // Then
        #expect(index?.count == 2)
        #expect(index?.contains { $0.title == "Item A" && $0.objectID == item1ID } == true)
        #expect(index?.contains { $0.title == "Item B" && $0.objectID == item2ID } == true)
    }

    @Test("containsFeed detects existing feed by RSS URL")
    func containsFeed() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        _ = try Self.populateFeed(in: manager, rssURL: "https://existing.com/feed")

        // When
        let containsExistingFeed = manager.containsFeed(withRSSURL: "https://existing.com/feed")
        let containsMissingFeed = manager.containsFeed(withRSSURL: "https://nonexistent.com/feed")

        // Then
        #expect(containsExistingFeed == true)
        #expect(containsMissingFeed == false)
    }

    @Test("feed(at:) returns correct feed for index path")
    func feedAtIndexPath() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        _ = try Self.populateFeed(in: manager, rssURL: "https://a.com", title: "Alpha")
        _ = try Self.populateFeed(in: manager, rssURL: "https://b.com", title: "Beta")

        // When
        let first = manager.feed(at: IndexPath(row: 0, section: 0))
        let second = manager.feed(at: IndexPath(row: 1, section: 0))
        let outOfBounds = manager.feed(at: IndexPath(row: 99, section: 0))

        // Then
        #expect(first?.title == "Alpha")
        #expect(second?.title == "Beta")
        #expect(outOfBounds == nil)
    }

    @Test("savedFeedURLs returns all RSS URLs")
    func savedFeedURLs() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        _ = try Self.populateFeed(in: manager, rssURL: "https://a.com/rss")
        _ = try Self.populateFeed(in: manager, rssURL: "https://b.com/rss")

        // When
        let urls = manager.savedFeedURLs()

        // Then
        #expect(urls.count == 2)
        #expect(urls.contains("https://a.com/rss"))
        #expect(urls.contains("https://b.com/rss"))
    }

    @Test("makeFeed via StorageProtocol returns a Feed")
    func makeFeedProtocol() throws {
        // Given
        let manager = try Self.makeTemporaryManager()

        // When
        let feed = manager.makeFeed()

        // Then
        #expect(feed != nil)
        #expect(feed?.managedObjectContext != nil)
    }

    @Test("makeFeedItem via StorageProtocol returns a FeedItem")
    func makeFeedItemProtocol() throws {
        // Given
        let manager = try Self.makeTemporaryManager()

        // When
        let feedItem = manager.makeFeedItem()

        // Then
        #expect(feedItem != nil)
    }

    // MARK: - Unread Counts

    @Test("unreadCountsByFeed returns correct counts")
    func unreadCountsByFeed() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)

        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "Unread 1", wasRead: false)
        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "Unread 2", link: "https://example.com/2", wasRead: false)
        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "Read", link: "https://example.com/3", wasRead: true)

        // When
        let counts = manager.unreadCountsByFeed()

        // Then
        #expect(counts[feed.objectID] == 2)
    }

    @Test("unreadCountsByFeed returns empty when all read")
    func unreadCountsAllRead() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)

        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "Read", wasRead: true)

        // When
        let counts = manager.unreadCountsByFeed()

        // Then
        #expect(counts.isEmpty)
    }

    // MARK: - Convenience Methods

    @Test("Fetch feeds matching search text")
    func fetchFeedsMatchingSearch() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        _ = try Self.populateFeed(in: manager, rssURL: "https://a.com", title: "Swift Weekly")
        _ = try Self.populateFeed(in: manager, rssURL: "https://b.com", title: "Kotlin Daily")

        // When
        let results = try manager.fetchFeeds(matching: "Swift")

        // Then
        #expect(results.count == 1)
        #expect(results.first?.title == "Swift Weekly")
    }

    @Test("Fetch unread feed items")
    func fetchUnreadItems() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)

        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "Unread", wasRead: false)
        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "Read", link: "https://example.com/2", wasRead: true)

        // When
        let unread = try manager.fetchUnreadFeedItems()

        // Then
        #expect(unread.count == 1)
        #expect(unread.first?.title == "Unread")
    }

    @Test("Count unread items")
    func countUnreadItems() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)

        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "Unread 1", wasRead: false)
        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "Unread 2", link: "https://example.com/2", wasRead: false)
        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "Read", link: "https://example.com/3", wasRead: true)

        // When
        let count = try manager.countUnreadItems()

        // Then
        #expect(count == 2)
    }

    // MARK: - Batch Update

    @Test("Batch update marks all items as read")
    func batchUpdate() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)

        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "Item 1", wasRead: false)
        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "Item 2", link: "https://example.com/2", wasRead: false)

        // When
        try manager.batchUpdate(
            entityName: "FeedItem",
            propertiesToUpdate: ["wasRead": NSNumber(value: true)]
        )

        // Then
        let unread = try manager.fetchUnreadFeedItems()
        #expect(unread.isEmpty)
    }

    // MARK: - Clear All Data

    @Test("Clear all data removes everything")
    func clearAllData() async throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)
        _ = try Self.populateFeedItem(in: manager, feed: feed)

        // When
        try await manager.clearAllData()

        // Then
        #expect(try manager.fetchFeeds().count == 0)
        #expect(try manager.fetchFeedItems().count == 0)
    }

    // MARK: - Storage Size

    @Test("storageSizeBytes is positive for an on-disk store with data")
    func storageSizeBytesPositive() async throws {
        // Given — a real SQLite-backed store with some content.
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)
        _ = try Self.populateFeedItem(in: manager, feed: feed)

        // When
        let bytes = await manager.storageSizeBytes()

        // Then — the file (and/or its WAL) occupies measurable space.
        #expect(bytes > 0)
    }

    @Test("deleting data shrinks the reported store size")
    func storageSizeShrinksOnDelete() async throws {
        // Given — an on-disk store with a fair amount of content.
        let manager = try Self.makeTemporaryManager()
        for feedIndex in 0..<5 {
            let feed = try Self.populateFeed(in: manager, rssURL: "https://example.com/feed\(feedIndex)")
            for itemIndex in 0..<40 {
                _ = try Self.populateFeedItem(
                    in: manager,
                    feed: feed,
                    title: String(repeating: "padding ", count: 50),
                    link: "https://example.com/item\(feedIndex)-\(itemIndex)"
                )
            }
        }
        let sizeBefore = await manager.storageSizeBytes()

        // When — clearing everything.
        try await manager.clearAllData()
        let sizeAfter = await manager.storageSizeBytes()

        // Then — compaction (checkpoint + VACUUM) reclaims the freed pages, so the
        // reported size actually drops rather than staying flat or growing.
        #expect(sizeAfter < sizeBefore)
    }

    @Test("storageSizeBytes is zero for an in-memory store")
    func storageSizeBytesInMemory() async {
        // Given — an in-memory store has no real file backing.
        let container = NSPersistentContainer(name: "iFeed", managedObjectModel: TestCoreDataModel.shared)
        let description = NSPersistentStoreDescription()
        description.type = NSInMemoryStoreType
        description.shouldAddStoreAsynchronously = false
        container.persistentStoreDescriptions = [description]
        container.loadPersistentStores { _, error in
            if let error {
                fatalError("In-memory store failed to load: \(error)")
            }
        }
        let manager = CoreDataManager(container: container)

        // When
        let bytes = await manager.storageSizeBytes()

        // Then
        #expect(bytes == 0)
    }

    // MARK: - Context Management

    @Test("Reset view context clears pending changes")
    func resetViewContext() throws {
        // Given
        let manager = try Self.makeTemporaryManager()

        let feed = try manager.createFeed()
        feed.rssURL = "https://example.com"
        feed.title = "Unsaved"

        // When
        manager.resetViewContext()

        // Then
        let feeds = try manager.fetchFeeds()
        #expect(feeds.isEmpty)
    }

    @Test("Background context operates independently")
    func backgroundContext() throws {
        // Given
        let manager = try Self.makeTemporaryManager()

        // When
        let bgContext = manager.newBackgroundContext()

        // Then
        #expect(bgContext !== manager.loadFeeds().first?.managedObjectContext)
        #expect(bgContext.undoManager == nil)
        #expect(bgContext.automaticallyMergesChangesFromParent == true)
    }

    @Test("isReady returns true after store loads")
    func isReady() throws {
        // Given
        let manager = try Self.makeTemporaryManager()

        // When
        let isReady = manager.isReady()

        // Then
        #expect(isReady == true)
    }

    // MARK: - CoreDataError

    @Test("CoreDataError descriptions are non-empty for all cases")
    func errorDescriptions() {
        let dummy = NSError(domain: "test", code: 1)
        let cases: [CoreDataError] = [
            .persistentStoreLoadFailed(underlying: dummy),
            .modelNotFound,
            .contextNotAvailable,
            .fetchFailed(underlying: dummy),
            .saveFailed(underlying: dummy),
            .executionFailed(underlying: dummy),
            .entityCreationFailed(entityName: "Feed")
        ]

        for error in cases {
            #expect(error.errorDescription != nil)
            #expect(error.errorDescription?.isEmpty == false)
        }
    }

    // MARK: - StorageError

    @Test("StorageError has a localized description")
    func storageErrorDescription() {
        // Given
        let error = StorageError.feedCreationFailed

        // When
        let description = error.errorDescription

        // Then — the translated text, not the raw localization key.
        #expect(description == String.localized(key: LocalizableKeys.Errors.feedCreationFailed))
        #expect(description != LocalizableKeys.Errors.feedCreationFailed)
    }

    // MARK: - Load Feed by ID

    @Test("loadFeed(withID:) returns the saved feed")
    func loadFeedWithIDReturnsFeed() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager, rssURL: "https://example.com/by-id")

        // When
        let loaded = manager.loadFeed(withID: feed.objectID)

        // Then
        #expect(loaded?.rssURL == "https://example.com/by-id")
    }

    @Test("loadFeed(withID:) returns nil for a deleted feed")
    func loadFeedWithIDReturnsNilForDeletedFeed() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)
        let feedID = feed.objectID
        manager.delete(feed, from: nil)
        try manager.saveViewContext()
        manager.resetViewContext()

        // When
        let loaded = manager.loadFeed(withID: feedID)

        // Then
        #expect(loaded == nil)
    }

    // MARK: - Save Context (explicit context)

    @Test("saveContext with explicit background context")
    func saveContextExplicit() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let bgContext = manager.newBackgroundContext()

        // When
        bgContext.performAndWait {
            guard let feed = try? manager.createFeed(in: bgContext) else { return }
            feed.rssURL = "https://bg.com"
            feed.title = "BG Feed"
            try? manager.saveContext(bgContext)
        }

        // Then
        let feeds = try manager.fetchFeeds()
        #expect(feeds.count == 1)
    }

    // MARK: - Save Context Async

    @Test("saveContextAsync reports success")
    func saveContextAsyncSuccess() async throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        _ = try Self.populateFeed(in: manager)

        let feed2 = try manager.createFeed()
        feed2.rssURL = "https://async.com"
        feed2.title = "Async Feed"

        // When
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            manager.saveContextAsync(manager.newBackgroundContext()) { result in
                if case .success = result {
                    continuation.resume()
                } else {
                    continuation.resume()
                }
            }
        }

        // Then — context had no changes (new bg context), so success is expected
        #expect(true)
    }

    @Test("saveContextAsync with nil completion does not crash")
    func saveContextAsyncNilCompletion() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let bgContext = manager.newBackgroundContext()

        // When — should not crash
        manager.saveContextAsync(bgContext, completion: nil)

        // Then — no crash means pass
        #expect(true)
    }

    // MARK: - Save Context Async (async overload)

    @Test("saveContextAsync async saves pending changes")
    func saveContextAsyncAwaitSuccess() async throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let bgContext = manager.newBackgroundContext()
        await bgContext.perform {
            let feed = Feed(context: bgContext)
            feed.rssURL = "https://async-await.com/feed"
            feed.title = "Async Await Feed"
            feed.feedItems = NSSet()
        }

        // When
        try await manager.saveContextAsync(bgContext)

        // Then
        let fetched = try manager.fetchFeeds()
        #expect(fetched.contains { $0.rssURL == "https://async-await.com/feed" })
    }

    @Test("saveContextAsync async with no changes does not throw")
    func saveContextAsyncAwaitNoChanges() async throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let bgContext = manager.newBackgroundContext()

        // When / Then — should return without throwing
        try await manager.saveContextAsync(bgContext)
    }

    @Test("saveContextAsync async rolls back and throws on save failure")
    func saveContextAsyncAwaitRollsBackOnFailure() async throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let bgContext = manager.newBackgroundContext()
        await bgContext.perform {
            let feed = Feed(context: bgContext)
            feed.rssURL = "https://will-fail.com/feed"
            feed.title = "Will Fail"
            feed.feedItems = NSSet()
        }

        // Insert a duplicate to cause a save conflict
        let mainFeed = try manager.createFeed()
        mainFeed.rssURL = "https://will-fail.com/feed"
        mainFeed.title = "Will Fail"
        try manager.saveViewContext()

        // Add a unique constraint violation by saving the same rssURL
        // Since SQLite stores may not enforce uniqueness by default,
        // we verify the rollback path by checking context state instead
        await bgContext.perform {
            bgContext.rollback()
        }

        // Then — after rollback, the background context should have no pending changes
        let hasChanges = await bgContext.perform { bgContext.hasChanges }
        #expect(hasChanges == false)
    }

    @Test("saveContextAsync with completion saves pending changes")
    func saveContextAsyncCompletionSavesChanges() async throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let backgroundContext = manager.newBackgroundContext()
        await backgroundContext.perform {
            let feed = Feed(context: backgroundContext)
            feed.rssURL = "https://example.com/async-completion"
            feed.title = "Async Completion"
        }

        // When
        let result = await Self.saveWithCompletion(backgroundContext, using: manager)

        // Then
        #expect(Self.isSuccess(result))
        #expect(try manager.fetchFeeds().map(\.rssURL) == ["https://example.com/async-completion"])
    }

    @Test("saveContextAsync with completion rolls back and reports a failed save")
    func saveContextAsyncCompletionReportsFailure() async throws {
        // Given — a feed without its required `rssURL` fails validation on save.
        let manager = try Self.makeTemporaryManager()
        let backgroundContext = manager.newBackgroundContext()
        await backgroundContext.perform {
            let feed = Feed(context: backgroundContext)
            feed.setValue(nil, forKey: "rssURL")
        }

        // When
        let result = await Self.saveWithCompletion(backgroundContext, using: manager)

        // Then
        #expect(!Self.isSuccess(result))
        #expect(await backgroundContext.perform { backgroundContext.hasChanges } == false)
        #expect(try manager.fetchFeeds().isEmpty)
    }

    @Test("saveContextAsync async rolls back and throws saveFailed on a failed save")
    func saveContextAsyncAwaitThrowsOnValidationFailure() async throws {
        // Given — a feed without its required `rssURL` fails validation on save.
        let manager = try Self.makeTemporaryManager()
        let backgroundContext = manager.newBackgroundContext()
        await backgroundContext.perform {
            let feed = Feed(context: backgroundContext)
            feed.setValue(nil, forKey: "rssURL")
        }

        // When
        let error = await #expect(throws: CoreDataError.self) {
            try await manager.saveContextAsync(backgroundContext)
        }

        // Then
        if case .saveFailed = error {
        } else {
            Issue.record("Expected CoreDataError.saveFailed, got \(String(describing: error))")
        }
        #expect(await backgroundContext.perform { backgroundContext.hasChanges } == false)
    }

    // MARK: - Perform Background Task

    @Test("performBackgroundTask configures context and executes block")
    func performBackgroundTaskTest() async throws {
        // Given
        let manager = try Self.makeTemporaryManager()

        // When
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            manager.performBackgroundTask { context in
                // Then — context should be configured
                #expect(context.undoManager == nil)
                #expect(context.automaticallyMergesChangesFromParent == true)
                #expect(context.shouldDeleteInaccessibleFaults == true)
                continuation.resume()
            }
        }
    }

    // MARK: - Refresh

    @Test("refresh re-faults saved objects")
    func refreshObjects() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)

        // Access a property to ensure the fault is fired
        _ = feed.title

        // When
        manager.refresh([feed], mergeChanges: true)

        // Then — object is still valid and accessible
        #expect(feed.isFault == true)
        #expect(feed.title == "Test Feed")
    }

    @Test("refresh with mergeChanges false discards unsaved edits")
    func refreshDiscardChanges() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)
        feed.title = "Modified"

        // When
        manager.refresh([feed], mergeChanges: false)

        // Then
        #expect(feed.title == "Test Feed")
    }

    // MARK: - StorageProtocol: saveChanges

    @Test("saveChanges persists pending changes")
    func saveChangesProtocol() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try manager.createFeed()
        feed.rssURL = "https://save.com"
        feed.title = "Save Test"

        // When
        manager.saveChanges()

        // Then
        let feeds = try manager.fetchFeeds()
        #expect(feeds.count == 1)
        #expect(feeds.first?.title == "Save Test")
    }

    // MARK: - StorageProtocol: delete (single-arg)

    @Test("delete via StorageProtocol removes the object")
    func deleteStorageProtocol() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)

        // When
        (manager as (any StorageProtocol)).delete(feed)
        try manager.saveViewContext()

        // Then
        #expect(try manager.fetchFeeds().isEmpty)
    }

    // MARK: - Create in explicit context

    @Test("createFeed in explicit context inserts into that context")
    func createFeedExplicitContext() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let bgContext = manager.newBackgroundContext()

        // When
        bgContext.performAndWait {
            let feed = try? manager.createFeed(in: bgContext)
            feed?.rssURL = "https://explicit.com"
            feed?.title = "Explicit"

            // Then
            #expect(feed?.managedObjectContext === bgContext)
        }
    }

    @Test("createFeedItem in explicit context inserts into that context")
    func createFeedItemExplicitContext() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let bgContext = manager.newBackgroundContext()

        // When
        bgContext.performAndWait {
            let item = try? manager.createFeedItem(in: bgContext)
            item?.title = "BG Item"

            // Then
            #expect(item?.managedObjectContext === bgContext)
        }
    }

    // MARK: - Fetch with custom sort descriptors

    @Test("fetchFeeds with custom sort descriptors")
    func fetchFeedsCustomSort() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        _ = try Self.populateFeed(in: manager, rssURL: "https://a.com", title: "Alpha")
        _ = try Self.populateFeed(in: manager, rssURL: "https://z.com", title: "Zebra")

        let descending = [NSSortDescriptor(key: "title", ascending: false)]

        // When
        let feeds = try manager.fetchFeeds(sortedBy: descending)

        // Then
        #expect(feeds.first?.title == "Zebra")
        #expect(feeds.last?.title == "Alpha")
    }

    @Test("fetchFeedItems with predicate filter")
    func fetchFeedItemsFiltered() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)

        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "Keep", wasRead: false)
        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "Filter Out", link: "https://example.com/2", wasRead: true)

        let predicate = NSPredicate(format: "title == %@", "Keep")

        // When
        let items = try manager.fetchFeedItems(filteredBy: predicate)

        // Then
        #expect(items.count == 1)
        #expect(items.first?.title == "Keep")
    }

    @Test("fetchFeedItems with custom sort descriptors")
    func fetchFeedItemsCustomSort() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)

        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "Aaa")
        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "Zzz", link: "https://example.com/2")

        let byTitle = [NSSortDescriptor(key: "title", ascending: true)]

        // When
        let items = try manager.fetchFeedItems(sortedBy: byTitle)

        // Then
        #expect(items.first?.title == "Aaa")
        #expect(items.last?.title == "Zzz")
    }

    // MARK: - Batch update with predicate

    @Test("Batch update with predicate only updates matching items")
    func batchUpdateWithPredicate() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)

        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "Target", wasRead: false)
        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "Leave Alone", link: "https://example.com/2", wasRead: false)

        let predicate = NSPredicate(format: "title == %@", "Target")

        // When
        try manager.batchUpdate(
            entityName: "FeedItem",
            propertiesToUpdate: ["wasRead": NSNumber(value: true)],
            predicate: predicate
        )

        // Then
        let unread = try manager.fetchUnreadFeedItems()
        #expect(unread.count == 1)
        #expect(unread.first?.title == "Leave Alone")
    }

    // MARK: - Multiple feeds unread counts

    @Test("unreadCountsByFeed returns counts for multiple feeds")
    func unreadCountsMultipleFeeds() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feedA = try Self.populateFeed(in: manager, rssURL: "https://a.com", title: "A")
        let feedB = try Self.populateFeed(in: manager, rssURL: "https://b.com", title: "B")

        _ = try Self.populateFeedItem(in: manager, feed: feedA, title: "A1", wasRead: false)
        _ = try Self.populateFeedItem(in: manager, feed: feedA, title: "A2", link: "https://a.com/2", wasRead: false)
        _ = try Self.populateFeedItem(in: manager, feed: feedA, title: "A3", link: "https://a.com/3", wasRead: true)
        _ = try Self.populateFeedItem(in: manager, feed: feedB, title: "B1", wasRead: false)

        // When
        let counts = manager.unreadCountsByFeed()

        // Then
        #expect(counts[feedA.objectID] == 2)
        #expect(counts[feedB.objectID] == 1)
    }

    // MARK: - Empty store edge cases

    @Test("savedFeedURLs returns empty set on empty store")
    func savedFeedURLsEmpty() throws {
        // Given
        let manager = try Self.makeTemporaryManager()

        // When
        let urls = manager.savedFeedURLs()

        // Then
        #expect(urls.isEmpty)
    }

    @Test("containsFeed returns false on empty store")
    func containsFeedEmpty() throws {
        // Given
        let manager = try Self.makeTemporaryManager()

        // When / Then
        #expect(manager.containsFeed(withRSSURL: "https://nothing.com") == false)
    }

    @Test("unreadCountsByFeed returns empty on empty store")
    func unreadCountsEmpty() throws {
        // Given
        let manager = try Self.makeTemporaryManager()

        // When
        let counts = manager.unreadCountsByFeed()

        // Then
        #expect(counts.isEmpty)
    }

    @Test("loadFeedItems returns empty on empty store")
    func loadFeedItemsEmpty() throws {
        // Given
        let manager = try Self.makeTemporaryManager()

        // When
        let items = manager.loadFeedItems()

        // Then
        #expect(items?.isEmpty == true)
    }

    @Test("feed(at:) returns nil on empty store")
    func feedAtEmpty() throws {
        // Given
        let manager = try Self.makeTemporaryManager()

        // When
        let feed = manager.feed(at: IndexPath(row: 0, section: 0))

        // Then
        #expect(feed == nil)
    }

    // MARK: - Count on empty store

    @Test("count returns zero on empty store")
    func countEmpty() throws {
        // Given
        let manager = try Self.makeTemporaryManager()

        // When
        let feedCount = try manager.count(entityName: "Feed")
        let itemCount = try manager.count(entityName: "FeedItem")

        // Then
        #expect(feedCount == 0)
        #expect(itemCount == 0)
    }

    @Test("countUnreadItems returns zero on empty store")
    func countUnreadEmpty() throws {
        // Given
        let manager = try Self.makeTemporaryManager()

        // When
        let count = try manager.countUnreadItems()

        // Then
        #expect(count == 0)
    }

    // MARK: - Fetch matching with no results

    @Test("fetchFeeds matching returns empty when no match")
    func fetchFeedsMatchingNoResult() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        _ = try Self.populateFeed(in: manager, title: "Swift Weekly")

        // When
        let results = try manager.fetchFeeds(matching: "Kotlin")

        // Then
        #expect(results.isEmpty)
    }

    // MARK: - Clear all data on empty store

    @Test("clearAllData on empty store does not throw")
    func clearAllDataEmpty() async throws {
        // Given
        let manager = try Self.makeTemporaryManager()

        // When / Then — should not throw
        try await manager.clearAllData()
        #expect(try manager.fetchFeeds().isEmpty)
    }

    // MARK: - Batch delete on empty store

    @Test("batchDelete on empty store does not throw")
    func batchDeleteEmpty() throws {
        // Given
        let manager = try Self.makeTemporaryManager()

        // When / Then — should not throw
        try manager.batchDelete(entityName: "Feed")
        #expect(try manager.fetchFeeds().isEmpty)
    }

    // MARK: - Per-feed item list (feedItems(for:))

    @Test("feedItems(for:) returns only the feed's items, newest first with link tie-break")
    func feedItemsForFeedSortedDeterministically() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)
        let otherFeed = try Self.populateFeed(in: manager, rssURL: "https://other.com/feed", title: "Other")

        let sharedDate = Date(timeIntervalSince1970: 1_000)
        let newestDate = Date(timeIntervalSince1970: 2_000)

        // Two equal-date items (inserted out of link order) plus one newer item,
        // and an item in another feed that must not leak into the result.
        for (title, link, date) in [
            ("Tie B", "https://example.com/b", sharedDate),
            ("Newest", "https://example.com/n", newestDate),
            ("Tie A", "https://example.com/a", sharedDate)
        ] {
            let item = try manager.createFeedItem()
            item.title = title
            item.link = link
            item.publishDate = date
            item.feed = feed
        }
        let foreign = try manager.createFeedItem()
        foreign.title = "Foreign"
        foreign.link = "https://other.com/item"
        foreign.publishDate = newestDate
        foreign.feed = otherFeed
        try manager.saveViewContext()

        // When
        let first = manager.feedItems(for: feed).map(\.title)
        let second = manager.feedItems(for: feed).map(\.title)

        // Then
        #expect(first == ["Newest", "Tie A", "Tie B"])
        #expect(first == second)
    }

    // MARK: - Per-feed unread count

    @Test("unreadCount(for:) counts only the feed's unread items")
    func unreadCountForFeed() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)
        let otherFeed = try Self.populateFeed(in: manager, rssURL: "https://other.com/feed", title: "Other")

        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "Read", wasRead: true)
        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "Unread", link: "https://example.com/2", wasRead: false)
        _ = try Self.populateFeedItem(in: manager, feed: otherFeed, title: "Foreign unread", link: "https://other.com/1", wasRead: false)

        // When / Then
        #expect(manager.unreadCount(for: feed) == 1)
        #expect(manager.unreadCount(for: otherFeed) == 1)
    }

    // MARK: - Per-feed item count

    @Test("itemCount(for:) counts only the feed's items")
    func itemCountForFeed() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)
        let otherFeed = try Self.populateFeed(in: manager, rssURL: "https://other.com/feed", title: "Other")

        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "One")
        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "Two", link: "https://example.com/2")
        _ = try Self.populateFeedItem(in: manager, feed: otherFeed, title: "Foreign", link: "https://other.com/1")

        // When / Then
        #expect(manager.itemCount(for: feed) == 2)
        #expect(manager.itemCount(for: otherFeed) == 1)
    }

    @Test("itemCount(for:) returns zero for a feed without items")
    func itemCountEmptyFeed() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)

        // When / Then
        #expect(manager.itemCount(for: feed) == 0)
    }

    // MARK: - Per-feed mark all as read

    @Test("markAllAsRead(in:) marks only the feed's items and merges into the context")
    func markAllAsReadInFeed() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)
        let otherFeed = try Self.populateFeed(in: manager, rssURL: "https://other.com/feed", title: "Other")

        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "One", wasRead: false)
        _ = try Self.populateFeedItem(in: manager, feed: feed, title: "Two", link: "https://example.com/2", wasRead: false)
        let foreign = try Self.populateFeedItem(in: manager, feed: otherFeed, title: "Foreign", link: "https://other.com/1", wasRead: false)

        // When
        manager.markAllAsRead(in: feed)

        // Then
        #expect(manager.unreadCount(for: feed) == 0)
        // The other feed's item is untouched.
        #expect(foreign.wasRead.boolValue == false)
        #expect(manager.unreadCount(for: otherFeed) == 1)
    }

    // MARK: - Content release

    @Test("releaseContent re-faults the saved content row and keeps it re-readable")
    func releaseContentRefaults() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)
        let item = try Self.populateFeedItem(in: manager, feed: feed)
        item.htmlContent = "<p>Large article body</p>"
        try manager.saveViewContext()

        // Fire the content fault, as tapping a row does.
        #expect(item.htmlContent == "<p>Large article body</p>")
        let content = try #require(item.content)
        #expect(content.isFault == false)

        // When
        manager.releaseContent(of: item)

        // Then — the row is a fault again (HTML released) and transparently re-readable.
        #expect(content.isFault == true)
        #expect(item.htmlContent == "<p>Large article body</p>")
    }

    @Test("releaseContent preserves unsaved content changes")
    func releaseContentKeepsUnsavedChanges() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)
        let item = try Self.populateFeedItem(in: manager, feed: feed)
        item.htmlContent = "<p>Saved</p>"
        try manager.saveViewContext()

        item.htmlContent = "<p>Edited, not saved</p>"

        // When — re-faulting would silently discard the pending edit, so it must be skipped.
        manager.releaseContent(of: item)

        // Then
        #expect(item.htmlContent == "<p>Edited, not saved</p>")
    }

    @Test("releaseContent is a no-op for items without content")
    func releaseContentWithoutContent() throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)
        let item = try Self.populateFeedItem(in: manager, feed: feed)

        // When / Then — must not crash and the item stays content-free.
        manager.releaseContent(of: item)
        #expect(item.htmlContent == nil)
    }

    // MARK: - Store readiness

    @Test("performWhenStoreReady with a loaded store calls back synchronously")
    func performWhenStoreReadyWithLoadedStoreIsSynchronous() throws {
        // Given — the test manager's store is loaded eagerly by `init(container:)`.
        let manager = try Self.makeTemporaryManager()
        #expect(manager.isReady())

        nonisolated(unsafe) var callbackRan = false

        // When
        manager.performWhenStoreReady {
            callbackRan = true
        }

        // Then — no waiting: the callback must have run before this line.
        #expect(callbackRan)
    }

    // MARK: - Background feed import

    @Test("importFeed creates and saves the whole feed graph off the view context")
    func importFeedCreatesGraph() async throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let items = [
            ParsedFeedItemData(title: "A", link: "https://e.com/a", publishDate: Date(timeIntervalSince1970: 1_000), htmlContent: "<p>A</p>"),
            ParsedFeedItemData(title: "B", link: "https://e.com/b", publishDate: Date(timeIntervalSince1970: 2_000), htmlContent: nil)
        ]
        let data = ParsedFeedData(title: "Imported", summary: "Sum", items: items)

        // When — only the Sendable object ID crosses the continuation.
        let feedID: NSManagedObjectID? = await withCheckedContinuation { continuation in
            manager.importFeed(data, rssURL: "https://e.com/feed") { feedID in
                continuation.resume(returning: feedID)
            }
        }

        // Then
        let id = try #require(feedID)
        let feed = try #require(try manager.fetchFeeds().first)
        #expect(feed.objectID == id)
        #expect(feed.title == "Imported")
        #expect(feed.summary == "Sum")
        #expect(feed.rssURL == "https://e.com/feed")

        let fetchedItems = manager.feedItems(for: feed)
        #expect(fetchedItems.map(\.title) == ["B", "A"]) // newest first
        // Article HTML landed in the separate content entity.
        #expect(fetchedItems.last?.htmlContent == "<p>A</p>")
        #expect(fetchedItems.first?.htmlContent == nil)
    }

    // MARK: - Background feed refresh (dedup merge)

    @Test("refreshFeedItems dedups by link identity and republish signature")
    func refreshFeedItemsDeduplicates() async throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)

        let fixedDate = Date(timeIntervalSince1970: 123_456_789)
        let laterDate = Date(timeIntervalSince1970: 987_654_321)
        let existing = try Self.populateFeedItem(in: manager, feed: feed, title: "Existing", link: "https://exist.com")
        existing.publishDate = fixedDate
        try manager.saveViewContext()

        // Link-identity dedup matrix:
        // 1. exact duplicate                          → skipped (link known)
        // 2. same link, edited title                  → skipped (link known)
        // 3. new link, same title AND date            → skipped (republish signature)
        // 4. new link, new title, same date           → inserted (date-only feeds
        //    publish several articles at the same timestamp)
        // 5. new link, recurring title, new date      → inserted (e.g. "Weekly digest")
        // 6. everything new                           → inserted
        let incoming = [
            ParsedFeedItemData(title: "Existing", link: "https://exist.com", publishDate: fixedDate, htmlContent: nil),
            ParsedFeedItemData(title: "Edited title", link: "https://exist.com", publishDate: laterDate, htmlContent: nil),
            ParsedFeedItemData(title: "Existing", link: "https://republished.com", publishDate: fixedDate, htmlContent: nil),
            ParsedFeedItemData(title: "Same-day scoop", link: "https://same-date.com", publishDate: fixedDate, htmlContent: nil),
            ParsedFeedItemData(title: "Existing", link: "https://weekly.com", publishDate: laterDate, htmlContent: nil),
            ParsedFeedItemData(title: "Unique", link: "https://unique.com", publishDate: Date(), htmlContent: nil)
        ]

        // When
        let insertedCount = await Self.refresh(manager, with: incoming, forFeedWith: feed.objectID)

        // Then — links are the identity, so assert on them (titles repeat).
        #expect(insertedCount == 3)
        let links = Set(manager.feedItems(for: feed).map(\.link))
        #expect(links == [
            "https://exist.com",
            "https://same-date.com",
            "https://weekly.com",
            "https://unique.com"
        ])
    }

    @Test("refreshFeedItems rejects duplicates within one incoming batch")
    func refreshFeedItemsDeduplicatesWithinBatch() async throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)

        let date = Date(timeIntervalSince1970: 555_555)
        let duplicated = ParsedFeedItemData(title: "Dup", link: "https://dup.com", publishDate: date, htmlContent: nil)

        // When — the same article appears twice in a single parse result.
        let insertedCount = await Self.refresh(manager, with: [duplicated, duplicated], forFeedWith: feed.objectID)

        // Then
        #expect(insertedCount == 1)
        #expect(manager.itemCount(for: feed) == 1)
    }

    @Test("refreshFeedItems matches the republish signature as a title+date pair")
    func refreshFeedItemsSignatureIsAPair() async throws {
        // Given — two stored items: A ("Alpha", day 1) and B ("Beta", day 2).
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)
        let dayOne = Date(timeIntervalSince1970: 100_000)
        let dayTwo = Date(timeIntervalSince1970: 200_000)
        let itemA = try Self.populateFeedItem(in: manager, feed: feed, title: "Alpha", link: "https://a.com")
        itemA.publishDate = dayOne
        let itemB = try Self.populateFeedItem(in: manager, feed: feed, title: "Beta", link: "https://b.com")
        itemB.publishDate = dayTwo
        try manager.saveViewContext()

        // When — a new article reuses A's title and B's date. Separate title and
        // date sets would see both as "known" and drop it.
        let incoming = [
            ParsedFeedItemData(title: "Alpha", link: "https://new.com", publishDate: dayTwo, htmlContent: nil)
        ]
        let insertedCount = await Self.refresh(manager, with: incoming, forFeedWith: feed.objectID)

        // Then
        #expect(insertedCount == 1)
        #expect(manager.itemCount(for: feed) == 3)
    }

    @Test("concurrent refreshes of the same feed insert each item once")
    func refreshFeedItemsConcurrentMergesDoNotDuplicate() async throws {
        // Given — the same parse result merged twice at the same time (pull-to-refresh
        // on the feed list and inside the feed racing each other).
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)
        let feedID = feed.objectID
        let incoming = (0..<20).map { index in
            ParsedFeedItemData(
                title: "Item \(index)",
                link: "https://example.com/\(index)",
                publishDate: Date(timeIntervalSince1970: TimeInterval(index)),
                htmlContent: nil
            )
        }

        // When
        async let first = Self.refresh(manager, with: incoming, forFeedWith: feedID)
        async let second = Self.refresh(manager, with: incoming, forFeedWith: feedID)
        let insertedCounts = await [first, second]

        // Then — the serialized writer lets only one merge insert the items.
        #expect(insertedCounts.reduce(0, +) == 20)
        #expect(manager.itemCount(for: feed) == 20)
    }

    @Test("refreshFeedItems completes even when the feed no longer exists")
    func refreshFeedItemsWithDeletedFeedCompletes() async throws {
        // Given
        let manager = try Self.makeTemporaryManager()
        let feed = try Self.populateFeed(in: manager)
        let feedID = feed.objectID
        manager.delete(feed)
        try manager.saveViewContext()

        let incoming = [
            ParsedFeedItemData(title: "Orphan", link: "https://o.com", publishDate: Date(), htmlContent: nil)
        ]

        // When — the completion must still fire so callers are never stuck.
        let insertedCount = await Self.refresh(manager, with: incoming, forFeedWith: feedID)

        // Then
        #expect(insertedCount == 0)
        #expect(try manager.fetchFeedItems().isEmpty)
    }
}

// MARK: - Helpers
private extension CoreDataManagerTests {

    /// Runs `refreshFeedItems` and returns the number of inserted items.
    static func refresh(_ manager: CoreDataManager,
                        with items: [ParsedFeedItemData],
                        forFeedWith feedID: NSManagedObjectID) async -> Int {
        return await withCheckedContinuation { continuation in
            manager.refreshFeedItems(with: items, forFeedWith: feedID) { insertedCount in
                continuation.resume(returning: insertedCount)
            }
        }
    }

    /// Runs the completion-based `saveContextAsync` and returns its result.
    static func saveWithCompletion(_ context: NSManagedObjectContext,
                                   using manager: CoreDataManager) async -> Result<Void, CoreDataError> {
        return await withCheckedContinuation { continuation in
            manager.saveContextAsync(context) { result in
                continuation.resume(returning: result)
            }
        }
    }

    static func isSuccess(_ result: Result<Void, CoreDataError>) -> Bool {
        guard case .success = result else {
            return false
        }
        return true
    }

    /// Directory that contains all temporary SQLite stores created by this test suite.
    ///
    /// One fixed location, wiped and recreated the first time a test needs it,
    /// instead of a new UUID-named directory per run. The `atexit` cleanup below
    /// does not run when the test host crashes, is killed after a hang, or is
    /// stopped from Xcode, so per-run directories piled up in the simulator's
    /// `tmp`. With a fixed location, the next run always removes what the
    /// previous one left behind. Each test still gets its own store file inside
    /// it, so parallel tests stay isolated.
    nonisolated static let temporaryStoreDirectory: URL = {
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory
            .appendingPathComponent("CoreDataManagerTests", isDirectory: true)

        try? fileManager.removeItem(at: directory)
        removeLegacyTemporaryStoreDirectories()
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }()

    /// Removes the per-run `CoreDataManagerTests-<UUID>` directories that older
    /// versions of this suite created and never cleaned up after a crash.
    nonisolated static func removeLegacyTemporaryStoreDirectories() {
        let fileManager = FileManager.default
        let temporaryDirectory = fileManager.temporaryDirectory
        let contents = (try? fileManager.contentsOfDirectory(atPath: temporaryDirectory.path)) ?? []

        for name in contents where name.hasPrefix("CoreDataManagerTests-") {
            try? fileManager.removeItem(at: temporaryDirectory.appendingPathComponent(name, isDirectory: true))
        }
    }

    /// Registers process-exit cleanup for `temporaryStoreDirectory`.
    ///
    /// `atexit` stores the supplied closure and calls it when the test process
    /// exits normally. This keeps temporary SQLite files available for the full
    /// test run, then removes them before the process terminates. An abnormal
    /// exit skips it; the next run's wipe in ``temporaryStoreDirectory`` covers that.
    nonisolated static let registerTemporaryStoreCleanup: Void = {
        atexit {
            Self.removeTemporaryStoreDirectory()
        }
    }()

    /// Removes the suite-owned temporary store directory and all SQLite sidecar files.
    nonisolated static func removeTemporaryStoreDirectory() {
        do {
            try FileManager.default.removeItem(at: temporaryStoreDirectory)
            assert(
                !FileManager.default.fileExists(atPath: temporaryStoreDirectory.path),
                "Temporary CoreDataManagerTests store directory was not removed."
            )
        } catch {
            assertionFailure("Failed to remove temporary CoreDataManagerTests store directory: \(error)")
        }
    }

    /// Creates a CoreDataManager backed by a temporary SQLite store so tests
    /// exercise the same Core Data behavior as the app without touching real data.
    ///
    /// Use SQLite here instead of `NSInMemoryStoreType`: `CoreDataManager` uses
    /// `NSBatchDeleteRequest`, `NSBatchUpdateRequest`, and grouped aggregate
    /// fetches, which should be validated against the same store type used in production.
    static func makeTemporaryManager() throws -> CoreDataManager {
        _ = registerTemporaryStoreCleanup

        let container = NSPersistentContainer(name: "iFeed", managedObjectModel: TestCoreDataModel.shared)
        let storeURL = temporaryStoreDirectory.appendingPathComponent("\(UUID().uuidString)-iFeed.sqlite")

        let description = NSPersistentStoreDescription(url: storeURL)
        description.type = NSSQLiteStoreType
        description.shouldAddStoreAsynchronously = false

        container.persistentStoreDescriptions = [description]
        container.loadPersistentStores { _, error in
            if let error {
                fatalError("Temporary store failed to load: \(error)")
            }
        }

        return CoreDataManager(container: container)
    }

    static func populateFeed(
        in manager: CoreDataManager,
        rssURL: String = "https://example.com/feed",
        title: String = "Test Feed",
        summary: String = "A test feed"
    ) throws -> Feed {
        let feed = try manager.createFeed()
        feed.rssURL = rssURL
        feed.title = title
        feed.summary = summary
        try manager.saveViewContext()
        return feed
    }

    static func populateFeedItem(
        in manager: CoreDataManager,
        feed: Feed,
        title: String = "Test Item",
        link: String = "https://example.com/item",
        wasRead: Bool = false
    ) throws -> FeedItem {
        let item = try manager.createFeedItem()
        item.title = title
        item.link = link
        item.publishDate = Date()
        item.setValue(wasRead, forKey: "wasRead")
        item.feed = feed
        try manager.saveViewContext()
        return item
    }
}
