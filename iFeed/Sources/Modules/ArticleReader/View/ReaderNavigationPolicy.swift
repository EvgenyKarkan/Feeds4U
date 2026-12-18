//
//  ReaderNavigationPolicy.swift
//  iFeed
//
//  Created by Evgeny Karkan on 21.11.2026.
//  Copyright © 2026 Evgeny Karkan. All rights reserved.
//

import WebKit

/// Decides what the article reader's web view does with a navigation request.
///
/// The reader shows untrusted feed HTML. Before this policy, only tapped links
/// were intercepted and everything else was allowed, so the article itself could
/// replace the reader page with any website — through a `<meta http-equiv="refresh">`,
/// a form, or script. The reader page is now loaded exactly once; after that the
/// main frame never navigates.
enum ReaderNavigationPolicy: Equatable {
    /// Let WebKit perform the navigation.
    case allow
    /// Drop the navigation.
    case cancel
    /// Drop the navigation and open the URL in Safari instead.
    case openExternally(URL)

    /// - Parameters:
    ///   - navigationType: Type of the requested navigation.
    ///   - url: Target URL of the request.
    ///   - isMainFrame: `true` when the navigation targets the main frame. A `nil`
    ///     target frame (a `target="_blank"` link) counts as the main frame.
    ///   - hasLoadedReaderPage: `true` once the reader page navigation was allowed.
    static func decide(navigationType: WKNavigationType,
                       url: URL?,
                       isMainFrame: Bool,
                       hasLoadedReaderPage: Bool) -> ReaderNavigationPolicy {
        /// A tapped link always leaves the reader for Safari — also from inside
        /// an embedded frame.
        if navigationType == .linkActivated, let url {
            return .openExternally(url)
        }

        /// Embedded frames (e.g. a video player) load and navigate inside their
        /// own box and cannot replace the article, so they keep working.
        guard isMainFrame else {
            return .allow
        }

        /// The first main-frame navigation is the app's own `loadHTMLString`.
        return hasLoadedReaderPage ? .cancel : .allow
    }
}
