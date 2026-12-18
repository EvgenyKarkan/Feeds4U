//
//  ParsedFeedItemData.swift
//  iFeed
//
//  Created by Evgeny Karkan on 12.05.2026.
//  Copyright © 2026 Evgeny Karkan. All rights reserved.
//

import FeedKit
import Foundation

/// A normalized, sendable representation of a parsed feed item.
///
/// `ParsedFeedItemData` keeps only the fields required to create the app's
/// `FeedItem` entity. It is built on the background parsing queue from
/// FeedKit-specific RSS, Atom, or JSON item models and can then be safely passed
/// across queue boundaries.
struct ParsedFeedItemData: Sendable {
    /// The item title, or a fallback value when the source omits one.
    let title: String

    /// The canonical URL string for the item.
    let link: String

    /// The item's publication date, or the creation date when the source omits one.
    let publishDate: Date

    /// HTML body of the article, if provided by the feed.
    ///
    /// Taken from the full-content element (`content:encoded`, Atom `content`,
    /// JSON `content_html`) and, when the feed has none, from the short-form
    /// element (RSS `description`, Atom `summary`). Many feeds put the whole
    /// article into `description` only; without the fallback those articles
    /// could never open in the offline reader. The short-form element is used
    /// only when it holds at least ``minimumSummaryArticleLength`` characters of
    /// text (see ``articleBody(fromSummary:)``): a teaser with "Read more…" must
    /// keep opening the full article in Safari, not a cut-off copy in the reader.
    let htmlContent: String?
}

// MARK: - Inits
extension ParsedFeedItemData {

    /// Creates normalized item data from an RSS feed item.
    ///
    /// Returns `nil` when the RSS item does not provide a link, because the app
    /// requires a URL to create a usable feed item.
    ///
    /// - Parameter rssFeedItem: The RSS item returned by FeedKit.
    init?(rssFeedItem: RSSFeedItem) {
        guard let link = rssFeedItem.link else {
            return nil
        }

        self.init(
            title: rssFeedItem.title ?? "N/A",
            link: link,
            publishDate: rssFeedItem.pubDate ?? Date(),
            htmlContent: rssFeedItem.content?.contentEncoded ?? Self.articleBody(fromSummary: rssFeedItem.description)
        )
    }

    /// Creates normalized item data from an Atom feed entry.
    ///
    /// Returns `nil` when the Atom entry does not provide a link, because the app
    /// requires a URL to create a usable feed item.
    ///
    /// The article link is the `alternate` link (RFC 4287: a link without `rel`
    /// is `alternate` too). Entries often list other links first — Blogger puts
    /// `rel="replies"` (the comments feed) before the article — so taking the
    /// first link opened an XML comments feed instead of the article. The first
    /// link with an `href` remains the fallback for entries without an
    /// `alternate` link.
    ///
    /// The date falls back to `updated`: Atom makes `published` optional but
    /// `updated` mandatory, so many feeds (e.g. GitHub) carry only `updated`.
    /// Falling back straight to "now" gave every such entry the refresh time and
    /// scrambled the newest-first order.
    ///
    /// - Parameter atomFeedItem: The Atom entry returned by FeedKit.
    init?(atomFeedItem: AtomFeedEntry) {
        let links = atomFeedItem.links ?? []
        let alternateLink = links.first { link in
            let relation = link.attributes?.rel?.lowercased() ?? "alternate"
            return relation == "alternate" && link.attributes?.href != nil
        }
        let fallbackLink = links.first { $0.attributes?.href != nil }

        guard let link = (alternateLink ?? fallbackLink)?.attributes?.href else {
            return nil
        }

        self.init(
            title: atomFeedItem.title ?? "N/A",
            link: link,
            publishDate: atomFeedItem.published ?? atomFeedItem.updated ?? Date(),
            htmlContent: atomFeedItem.content?.value ?? Self.articleBody(fromSummary: atomFeedItem.summary?.value)
        )
    }

    /// Creates normalized item data from a JSON Feed item.
    ///
    /// Returns `nil` when the JSON Feed item does not provide a URL, because the
    /// app requires one to create a usable feed item.
    ///
    /// - Parameter jsonFeedItem: The JSON Feed item returned by FeedKit.
    init?(jsonFeedItem: JSONFeedItem) {
        guard let link = jsonFeedItem.url else {
            return nil
        }

        self.init(
            title: jsonFeedItem.title ?? "N/A",
            link: link,
            publishDate: jsonFeedItem.datePublished ?? Date(),
            htmlContent: jsonFeedItem.contentHtml
        )
    }
}

// MARK: - Summary fallback
extension ParsedFeedItemData {

    /// Plain-text length from which an RSS `description` / Atom `summary` counts
    /// as the whole article and not as a teaser.
    ///
    /// Teasers are one to three sentences (a WordPress excerpt is 55 words,
    /// about 350 characters); articles are much longer.
    static let minimumSummaryArticleLength = 500

    /// `summary` when it is long enough to be the article itself, otherwise `nil`.
    ///
    /// The length is measured on the text without markup: a teaser wrapped in an
    /// `<img>` tag with a long URL must not pass as an article.
    static func articleBody(fromSummary summary: String?) -> String? {
        guard let summary else {
            return nil
        }

        let text = HTMLPlainText.extract(from: summary, maxLength: minimumSummaryArticleLength)
        guard text.hasAtLeast(characterCount: minimumSummaryArticleLength) else {
            return nil
        }
        return summary
    }
}
