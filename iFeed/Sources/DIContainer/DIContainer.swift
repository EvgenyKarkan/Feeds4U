//
//  DIContainer.swift
//  iFeed
//
//  Created by Evgeny Karkan on 09.05.2026.
//  Copyright © 2026 Evgeny Karkan. All rights reserved.
//

import Foundation

// MARK: - DIContainerProtocol

/// Conforms to `FeedsDependencies`, `FeedItemsDependencies`, `ExploreFeedsDependencies`
/// per the Interface Segregation Principle, Dependency Narrowing
@MainActor
protocol DIContainerProtocol: FeedsDependencies, FeedItemsDependencies, ExploreFeedsDependencies {
    func parser() -> any ParserProtocol
    func feedFetcher() -> any FeedFetching
    func localSearch() -> any Searchable
    func exploreService() -> any ExploreFeedsServiceProtocol
    func storage() -> any StorageProtocol
    func keyedStorage() -> any KeyedStorageProtocol
    func summarizer() -> any SummarizationServiceProtocol
    func opmlParser() -> any OPMLParsing
}

// MARK: - DIContainer
@MainActor
final class DIContainer: SharedInstancesContainer {

    /// Creates the storage that ``storage()`` shares within this container.
    private let makeStorage: @MainActor () -> any StorageProtocol

    /// - Parameter makeStorage: Creates the storage, called at most once per
    ///   container. Injectable so tests can wire a mock instead of opening the
    ///   real on-disk store. Defaults to ``makeDefaultStorage()``.
    init(makeStorage: @escaping @MainActor () -> any StorageProtocol = DIContainer.makeDefaultStorage) {
        self.makeStorage = makeStorage
        super.init()
    }

    /// The app's storage: the UI-test store override in DEBUG UI-test runs,
    /// otherwise the Core Data store on disk.
    static func makeDefaultStorage() -> any StorageProtocol {
        #if DEBUG
        if let override = UITestSupport.storageOverride {
            return override
        }
        #endif
        return CoreDataManager()
    }
}

// MARK: - DIContainerProtocol
extension DIContainer: DIContainerProtocol {

    /// Intentionally NOT shared: `Parser` holds a single weak delegate and cancels
    /// any in-flight parse when a new one begins. A shared instance would let one
    /// module hijack another module's active parse (and deliver its cancel callback
    /// to the wrong delegate), e.g. adding a feed while a pull-to-refresh is running.
    func parser() -> any ParserProtocol {
        #if DEBUG
        if UITestSupport.isUITesting {
            return UITestParser()
        }
        #endif
        return Parser(fetcher: feedFetcher())
    }

    /// Shared: the fetcher is stateless apart from its `URLSession`, and one
    /// session lets every parser reuse the same connection pool.
    func feedFetcher() -> any FeedFetching {
        return shared {
            return FeedFetcher()
        }
    }

    func localSearch() -> any Searchable {
        return shared {
            return Search(storage: storage())
        }
    }

    func exploreService() -> any ExploreFeedsServiceProtocol {
        return shared {
            return ExploreFeedsService()
        }
    }

    func summarizer() -> any SummarizationServiceProtocol {
        return shared {
            return SummarizationService()
        }
    }

    /// Shared: every module must read and write the same store.
    func storage() -> any StorageProtocol {
        return shared {
            return makeStorage()
        }
    }

    func foldersManager() -> any FeedFolderManaging {
        #if DEBUG
        if let defaults = UITestSupport.foldersDefaultsOverride {
            return shared {
                return FeedFolderManager(defaults: defaults)
            }
        }
        #endif
        return shared {
            return FeedFolderManager()
        }
    }

    func keyedStorage() -> any KeyedStorageProtocol {
        #if DEBUG
        if let override = UITestSupport.keyedStorageOverride {
            return override
        }
        #endif
        return shared {
            return UserDefaults.standard
        }
    }

    /// Intentionally NOT shared: `OPMLParser` is a stateless value type with no
    /// resources to reuse, so a fresh instance per call is the simplest correct wiring.
    func opmlParser() -> any OPMLParsing {
        return OPMLParser()
    }
}
