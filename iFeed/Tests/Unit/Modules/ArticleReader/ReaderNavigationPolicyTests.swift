//
//  ReaderNavigationPolicyTests.swift
//  iFeedTests
//
//  Created by Evgeny Karkan on 21.11.2026.
//  Copyright © 2026 Evgeny Karkan. All rights reserved.
//

import Foundation
import Testing
import WebKit
@testable import iFeed

@Suite("ReaderNavigationPolicy Tests")
struct ReaderNavigationPolicyTests {

    @Test func decide_forInitialMainFrameLoad_allows() {
        // Given
        let hasLoadedReaderPage = false

        // When
        let policy = ReaderNavigationPolicy.decide(
            navigationType: .other,
            url: URL(string: "https://example.com/article"),
            isMainFrame: true,
            hasLoadedReaderPage: hasLoadedReaderPage
        )

        // Then
        #expect(policy == .allow)
    }

    @Test func decide_forMainFrameNavigationAfterLoad_cancels() {
        // Given — e.g. a `<meta http-equiv="refresh">` inside the feed HTML.
        let hasLoadedReaderPage = true

        // When
        let policy = ReaderNavigationPolicy.decide(
            navigationType: .other,
            url: URL(string: "https://attacker.example"),
            isMainFrame: true,
            hasLoadedReaderPage: hasLoadedReaderPage
        )

        // Then
        #expect(policy == .cancel)
    }

    @Test func decide_forFormSubmissionAfterLoad_cancels() {
        // Given
        let hasLoadedReaderPage = true

        // When
        let policy = ReaderNavigationPolicy.decide(
            navigationType: .formSubmitted,
            url: URL(string: "https://attacker.example/form"),
            isMainFrame: true,
            hasLoadedReaderPage: hasLoadedReaderPage
        )

        // Then
        #expect(policy == .cancel)
    }

    @Test func decide_forTappedLink_opensExternally() throws {
        // Given
        let url = try #require(URL(string: "https://example.com/other"))

        // When
        let policy = ReaderNavigationPolicy.decide(
            navigationType: .linkActivated,
            url: url,
            isMainFrame: true,
            hasLoadedReaderPage: true
        )

        // Then
        #expect(policy == .openExternally(url))
    }

    @Test func decide_forTappedLinkInsideFrame_opensExternally() throws {
        // Given
        let url = try #require(URL(string: "https://example.com/from-frame"))

        // When
        let policy = ReaderNavigationPolicy.decide(
            navigationType: .linkActivated,
            url: url,
            isMainFrame: false,
            hasLoadedReaderPage: true
        )

        // Then
        #expect(policy == .openExternally(url))
    }

    @Test func decide_forEmbeddedFrameLoad_allows() {
        // Given — e.g. an embedded video player.
        let hasLoadedReaderPage = true

        // When
        let policy = ReaderNavigationPolicy.decide(
            navigationType: .other,
            url: URL(string: "https://video.example/embed/1"),
            isMainFrame: false,
            hasLoadedReaderPage: hasLoadedReaderPage
        )

        // Then
        #expect(policy == .allow)
    }
}
