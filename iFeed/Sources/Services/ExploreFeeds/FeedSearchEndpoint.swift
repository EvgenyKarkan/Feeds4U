//
//  FeedSearchEndpoint.swift
//  iFeed
//
//  Created by Evgeny Karkan on 21.11.2026.
//  Copyright © 2026 Evgeny Karkan. All rights reserved.
//

import Foundation

/// Builds the FeedSearch.dev request URL for a web page.
///
/// Shared by ``ExploreFeedsService`` and the Cloudflare-bypass web view, which
/// both query the same endpoint.
enum FeedSearchEndpoint {

    /// Characters allowed unescaped inside the value of the `url` query parameter.
    ///
    /// `.urlQueryAllowed` alone is wrong for a *value*: it keeps `&`, `=`, `+`
    /// and `?` unescaped because they are legal in a query as a whole. The page
    /// `https://site.com/p?a=1&b=2` then turned into the API parameters
    /// `url=https://site.com/p?a=1` and `b=2`, so the API searched a truncated
    /// address (and `+` would be read as a space).
    private static let queryValueAllowed = CharacterSet.urlQueryAllowed
        .subtracting(CharacterSet(charactersIn: "&=+?#"))

    /// - Parameter webPage: Address of the page to scan for feeds.
    /// - Returns: The request URL, or `nil` for an empty page address.
    static func url(for webPage: String) -> URL? {
        guard !webPage.isEmpty,
              let encodedWebPage = webPage.addingPercentEncoding(withAllowedCharacters: queryValueAllowed) else {
            return nil
        }
        return URL(string: "https://feedsearch.dev/api/v1/search?url=\(encodedWebPage)")
    }
}
