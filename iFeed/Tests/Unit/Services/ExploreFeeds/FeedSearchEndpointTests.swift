//
//  FeedSearchEndpointTests.swift
//  iFeedTests
//
//  Created by Evgeny Karkan on 21.11.2026.
//  Copyright © 2026 Evgeny Karkan. All rights reserved.
//

import Foundation
import Testing
@testable import iFeed

@Suite("FeedSearchEndpoint Tests")
struct FeedSearchEndpointTests {

    @Test func url_forPlainPage_buildsSearchRequest() throws {
        // Given
        let webPage = "https://example.com"

        // When
        let url = try #require(FeedSearchEndpoint.url(for: webPage))

        // Then
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.host == "feedsearch.dev")
        #expect(components.path == "/api/v1/search")
        #expect(components.queryItems?.first { $0.name == "url" }?.value == webPage)
    }

    @Test func url_forPageWithQuery_keepsTheWholePageAddressInOneParameter() throws {
        // Given — `&`, `=`, `+` and `?` must not split or alter the parameter.
        let webPage = "https://site.com/p?a=1&b=2+3#top"

        // When
        let url = try #require(FeedSearchEndpoint.url(for: webPage))

        // Then
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let items = components.queryItems ?? []
        #expect(items.count == 1)
        #expect(items.first?.name == "url")
        #expect(items.first?.value == webPage)
        #expect(url.absoluteString.contains("%26"))
        #expect(url.absoluteString.contains("%2B"))
    }

    @Test func url_forEmptyPage_returnsNil() {
        // Given
        let webPage = ""

        // When
        let url = FeedSearchEndpoint.url(for: webPage)

        // Then
        #expect(url == nil)
    }
}
