//
//  ReaderHTMLTemplateTests.swift
//  iFeedTests
//
//  Created by Evgeny Karkan on 21.11.2026.
//  Copyright © 2026 Evgeny Karkan. All rights reserved.
//

import Foundation
import Testing
import WebKit
@testable import iFeed

@Suite("ReaderHTMLTemplate Tests")
@MainActor
struct ReaderHTMLTemplateTests {

    // MARK: - Title escaping

    @Test func wrapInReaderTemplate_escapesTheTitle() {
        // Given
        let title = "Using <canvas> & \"quotes\" <img src=x onerror=alert(1)>"

        // When
        let html = ReaderHTMLTemplate.wrapInReaderTemplate("<p>Body</p>", title: title, isDarkMode: false)

        // Then
        #expect(html.contains("<h1>Using &lt;canvas&gt; &amp; &quot;quotes&quot; &lt;img src=x onerror=alert(1)&gt;</h1>"))
        #expect(!html.contains("<canvas>"))
        #expect(!html.contains("<img src=x"))
    }

    @Test func wrapInReaderTemplate_keepsTheBodyMarkup() {
        // Given
        let body = "<p>Hello <b>world</b></p>"

        // When
        let html = ReaderHTMLTemplate.wrapInReaderTemplate(body, title: "T", isDarkMode: true)

        // Then
        #expect(html.contains(body))
        #expect(html.contains("data-theme=\"dark\""))
    }

    @Test func wrapInReaderTemplate_doesNotEmbedScripts() {
        // Given — page scripts are blocked in the reader; highlighting is injected.
        let body = "<pre><code>let x = 1</code></pre>"

        // When
        let html = ReaderHTMLTemplate.wrapInReaderTemplate(body, title: "T", isDarkMode: false)

        // Then
        #expect(!html.contains("<script>"))
    }

    // MARK: - Highlighting script

    @Test func highlightingScript_forPlainArticle_isNil() {
        // Given
        let body = "<p>No code here</p>"

        // When
        let script = ReaderHTMLTemplate.highlightingScript(for: body)

        // Then
        #expect(script == nil)
    }

    @Test func highlightingScript_forUppercaseCodeTag_isProvided() throws {
        // Given
        let body = "<PRE>let x = 1</PRE>"

        // When
        let script = try #require(ReaderHTMLTemplate.highlightingScript(for: body))

        // Then
        #expect(script.contains("hljs.highlightAll()"))
    }

    // MARK: - Web view configuration

    @Test func wrapInReaderTemplate_declaresContentSecurityPolicyInHead() throws {
        // Given
        let body = "<p>Body</p>"

        // When
        let html = ReaderHTMLTemplate.wrapInReaderTemplate(body, title: "T", isDarkMode: false)

        // Then — the policy must come before the untrusted body to apply to it.
        let policyRange = try #require(html.range(of: "http-equiv=\"Content-Security-Policy\""))
        let bodyRange = try #require(html.range(of: body))
        #expect(policyRange.lowerBound < bodyRange.lowerBound)
        #expect(html.contains("script-src 'none'"))
    }

    @Test func readerWebView_blocksPageScriptsButRunsAppScripts() async throws {
        // Given — a feed body with an inline script and an inline event handler,
        // plus code markup, so the highlighting user script is injected.
        let body = """
        <script>document.documentElement.dataset.inline = 'ran';</script>
        <img src="missing.png" onerror="document.documentElement.dataset.handler = 'ran'">
        <pre><code>let answer = 42</code></pre>
        """
        let html = ReaderHTMLTemplate.wrapInReaderTemplate(body, title: "T", isDarkMode: false)
        let highlightingScript = try #require(ReaderHTMLTemplate.highlightingScript(for: body))
        let configuration = ArticleReaderViewController.makeWebViewConfiguration()
        configuration.userContentController.addUserScript(
            ArticleReaderViewController.makeHighlightingUserScript(source: highlightingScript)
        )
        let webView = WKWebView(frame: .zero, configuration: configuration)

        // When
        try await WebViewLoadWaiter.loadHTMLString(html, baseURL: nil, in: webView)
        let inlineMarker = try await webView.evaluateJavaScript("document.documentElement.dataset.inline || 'blocked'") as? String
        let handlerMarker = try await webView.evaluateJavaScript("document.documentElement.dataset.handler || 'blocked'") as? String
        let isHighlighted = try await webView.evaluateJavaScript("document.querySelector('code.hljs') !== null") as? Bool
        let injectedResult = try await webView.evaluateJavaScript("6 * 7") as? Int

        // Then — feed scripts are blocked; the user script and evaluateJavaScript still run.
        #expect(inlineMarker == "blocked")
        #expect(handlerMarker == "blocked")
        #expect(isHighlighted == true)
        #expect(injectedResult == 42)
    }

    @Test func readerWebView_keepsJavaScriptEnabledForEmbeddedFrames() {
        // Given / When
        let configuration = ArticleReaderViewController.makeWebViewConfiguration()

        // Then — the switch applies to iframes too; page scripts are stopped by the CSP instead.
        #expect(configuration.defaultWebpagePreferences.allowsContentJavaScript)
    }
}
