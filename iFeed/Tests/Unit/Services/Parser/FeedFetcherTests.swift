//
//  FeedFetcherTests.swift
//  iFeedTests
//
//  Created by Evgeny Karkan on 21.11.2026.
//  Copyright © 2026 Evgeny Karkan. All rights reserved.
//

import Foundation
import os
import Testing
@testable import iFeed

@Suite("FeedFetcher Tests")
struct FeedFetcherTests {

    // MARK: - Success

    @Test func data_on200_returnsBody() async throws {
        // Given
        let url = try Self.uniqueURL()
        let body = Data("<rss/>".utf8)
        StubURLProtocol.register(.respond(statusCode: 200, body: body), for: url)
        defer {
            StubURLProtocol.unregister(url)
        }
        let sut = FeedFetcher(session: Self.makeStubbedSession())

        // When
        let data = try await sut.data(from: url)

        // Then
        #expect(data == body)
    }

    // MARK: - HTTP status

    @Test func data_onNon2xxStatus_throwsHTTPStatusError() async throws {
        // Given — an HTML error page must not reach the feed parser.
        let url = try Self.uniqueURL()
        StubURLProtocol.register(.respond(statusCode: 404, body: Data("<html>Not found</html>".utf8)), for: url)
        defer {
            StubURLProtocol.unregister(url)
        }
        let sut = FeedFetcher(session: Self.makeStubbedSession())

        // When
        let error = await #expect(throws: FeedFetcher.FetchError.self) {
            _ = try await sut.data(from: url)
        }

        // Then
        #expect(error == .httpStatus(404))
        #expect(error?.errorDescription?.isEmpty == false)
    }

    // MARK: - Error messages

    @Test(arguments: [
        (404, LocalizableKeys.Errors.feedNotFound),
        (410, LocalizableKeys.Errors.feedNotFound),
        (401, LocalizableKeys.Errors.feedAccessDenied),
        (403, LocalizableKeys.Errors.feedAccessDenied),
        (500, LocalizableKeys.Errors.feedServerError),
        (503, LocalizableKeys.Errors.feedServerError),
        (429, LocalizableKeys.Errors.unreadableFeed),
        (302, LocalizableKeys.Errors.unreadableFeed)
    ])
    func httpStatusError_describesTheStatus(statusCode: Int, expectedKey: String) {
        // Given
        let error = FeedFetcher.FetchError.httpStatus(statusCode)

        // When
        let description = error.errorDescription

        // Then
        #expect(description == String.localized(key: expectedKey))
    }

    @Test func httpStatusError_messagesDifferPerCategory() {
        // Given
        let notFound = FeedFetcher.FetchError.httpStatus(404)
        let accessDenied = FeedFetcher.FetchError.httpStatus(403)
        let serverError = FeedFetcher.FetchError.httpStatus(500)

        // When
        let descriptions = Set([notFound, accessDenied, serverError].compactMap(\.errorDescription))

        // Then — every key resolves to its own translated text, not the key itself.
        #expect(descriptions.count == 3)
        #expect(!descriptions.contains(LocalizableKeys.Errors.feedNotFound))
    }

    // MARK: - Cancellation

    @Test func data_whenTaskIsCancelled_stopsTheRequestAndThrows() async throws {
        // Given — a server that never answers.
        let url = try Self.uniqueURL()
        StubURLProtocol.register(.hang, for: url)
        defer {
            StubURLProtocol.unregister(url)
        }
        let sut = FeedFetcher(session: Self.makeStubbedSession())

        let task = Task {
            return try await sut.data(from: url)
        }
        await StubURLProtocol.waitUntilStarted(url)

        // When
        task.cancel()
        let result = await task.result

        // Then — the download is cancelled instead of running to completion.
        #expect(throws: (any Error).self) {
            _ = try result.get()
        }
        #expect(StubURLProtocol.wasStopped(url))
    }

    // MARK: - Default session

    @Test func makeDefaultSession_usesShortIdleTimeoutAndNoCache() {
        // Given
        let systemDefaultTimeout: TimeInterval = 60

        // When
        let configuration = FeedFetcher.makeDefaultSession().configuration

        // Then — a dead host is cut off quickly; a slow but live download may take longer.
        #expect(configuration.timeoutIntervalForRequest == FeedFetcher.requestTimeout)
        #expect(configuration.timeoutIntervalForRequest < systemDefaultTimeout)
        #expect(configuration.timeoutIntervalForResource == FeedFetcher.resourceTimeout)
        #expect(configuration.timeoutIntervalForResource > configuration.timeoutIntervalForRequest)
        #expect(configuration.waitsForConnectivity == false)
        #expect(configuration.requestCachePolicy == .reloadIgnoringLocalCacheData)
    }
}

// MARK: - Helpers
private extension FeedFetcherTests {

    /// A URL no other test uses, so tests running in parallel never share a stub.
    static func uniqueURL() throws -> URL {
        return try #require(URL(string: "https://feed-fetcher.test/\(UUID().uuidString)"))
    }

    static func makeStubbedSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}

// MARK: - StubURLProtocol

/// Transport-level stub: answers requests for registered URLs without network.
///
/// Stubs are keyed by the full URL (each test registers a unique one), so
/// parallel tests cannot see each other's responses.
private final class StubURLProtocol: URLProtocol, @unchecked Sendable {

    enum Behaviour: Sendable {
        case respond(statusCode: Int, body: Data)
        case hang
    }

    private struct Entry {
        var behaviour: Behaviour
        var didStart = false
        var didStop = false
    }

    private static let entries = OSAllocatedUnfairLock<[URL: Entry]>(initialState: [:])

    static func register(_ behaviour: Behaviour, for url: URL) {
        entries.withLock { $0[url] = Entry(behaviour: behaviour) }
    }

    static func unregister(_ url: URL) {
        entries.withLock { $0[url] = nil }
    }

    static func wasStopped(_ url: URL) -> Bool {
        return entries.withLock { $0[url]?.didStop ?? false }
    }

    static func waitUntilStarted(_ url: URL, timeout: Duration = .seconds(2)) async {
        let deadline = ContinuousClock.now + timeout
        while !(entries.withLock { $0[url]?.didStart ?? false }), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    override static func canInit(with request: URLRequest) -> Bool {
        return true
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest {
        return request
    }

    override func startLoading() {
        guard let url = request.url else {
            return
        }

        let behaviour = Self.entries.withLock { entries -> Behaviour? in
            entries[url]?.didStart = true
            return entries[url]?.behaviour
        }

        switch behaviour {
        case .respond(let statusCode, let body):
            guard let response = HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: nil) else {
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        case .hang:
            break
        case nil:
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
        }
    }

    override func stopLoading() {
        guard let url = request.url else {
            return
        }
        Self.entries.withLock { $0[url]?.didStop = true }
    }
}
