//
//  WebViewLoadWaiter.swift
//  iFeedTests
//
//  Created by Evgeny Karkan on 19.12.2026.
//  Copyright © 2026 Evgeny Karkan. All rights reserved.
//

import WebKit

/// Loads HTML into a `WKWebView` and suspends until the navigation has finished.
///
/// Driven by the navigation delegate, not by polling `isLoading`: `isLoading`
/// turns `true` only after the web content process has started the load, so a
/// poll can see `false` before the load even began, and any fixed deadline is
/// too short when the full suite runs and the WebKit processes launch slowly.
@MainActor
final class WebViewLoadWaiter: NSObject {

    private var continuation: CheckedContinuation<Void, any Error>?

    /// Loads `html` into `webView` and returns once the navigation has finished.
    ///
    /// - Throws: The navigation error, or `WebViewLoadError.webContentProcessTerminated`
    ///   when the web content process crashed during the load.
    static func loadHTMLString(_ html: String, baseURL: URL?, in webView: WKWebView) async throws {
        let waiter = WebViewLoadWaiter()
        let previousDelegate = webView.navigationDelegate
        webView.navigationDelegate = waiter

        defer {
            /// `navigationDelegate` is weak — this last use keeps the waiter
            /// alive until the load has ended.
            withExtendedLifetime(waiter) {}
            webView.navigationDelegate = previousDelegate
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            waiter.continuation = continuation
            webView.loadHTMLString(html, baseURL: baseURL)
        }
    }

    /// Errors produced by the waiter itself (navigation errors pass through).
    enum WebViewLoadError: Error {
        case webContentProcessTerminated
    }
}

// MARK: - WKNavigationDelegate
extension WebViewLoadWaiter: WKNavigationDelegate {

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finish(with: .success(()))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        finish(with: .failure(error))
    }

    func webView(_ webView: WKWebView,
                 didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: any Error) {
        finish(with: .failure(error))
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish(with: .failure(WebViewLoadError.webContentProcessTerminated))
    }
}

// MARK: - Private
private extension WebViewLoadWaiter {

    /// Resumes the continuation once; later callbacks are ignored.
    func finish(with result: Result<Void, any Error>) {
        continuation?.resume(with: result)
        continuation = nil
    }
}
