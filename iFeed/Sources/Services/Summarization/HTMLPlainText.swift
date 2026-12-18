//
//  HTMLPlainText.swift
//  iFeed
//
//  Created by Evgeny Karkan on 17.06.2026.
//  Copyright © 2026 Evgeny Karkan. All rights reserved.
//

import Foundation

/// Converts feed HTML into compact plain text suitable as a language-model
/// prompt.
///
/// Feeding raw markup to the model would waste the (small) on-device context
/// window on tags and inflate latency, so the article body is reduced to its
/// readable text before summarization. This is intentionally lightweight — a
/// best-effort strip, not a full HTML parser — because the model tolerates minor
/// noise. The caller runs it off the main actor so the regex passes never hitch
/// the UI.
enum HTMLPlainText {

    /// How much raw HTML to keep per output character before stripping. Tags
    /// inflate the source well beyond the readable text, so a 4× window over the
    /// requested `maxLength` comfortably yields enough plain text after stripping
    /// while keeping the regex passes off the *entire* (possibly huge) document.
    private static let rawCharactersPerOutputCharacter = 4

    /// Compiled once and reused — `replacingOccurrences(options: .regularExpression)`
    /// recompiles the pattern on every call, which is needless here.
    private static let scriptStyleRegex = try? NSRegularExpression(
        pattern: "<(script|style)[^>]*>[\\s\\S]*?</\\1>", options: [.caseInsensitive])
    /// A `<script>`/`<style>` element whose closing tag was cut off by the raw
    /// clip: everything from the opening tag to the end is code, not text.
    private static let unterminatedScriptStyleRegex = try? NSRegularExpression(
        pattern: "<(script|style)[^>]*>[\\s\\S]*$", options: [.caseInsensitive])
    private static let tagRegex = try? NSRegularExpression(pattern: "<[^>]+>")
    /// A tag cut in half by the raw clip (`<img src="…` with no `>`).
    private static let unterminatedTagRegex = try? NSRegularExpression(pattern: "<[^>]*$")
    private static let whitespaceRegex = try? NSRegularExpression(pattern: "\\s+")

    /// Entities common in feed content, in decoding order.
    ///
    /// An ordered array, not a dictionary: `&amp;` must be decoded **last**.
    /// Dictionary iteration order is random per process, so `&amp;lt;` (the
    /// literal text "&lt;") sometimes decoded once to "&lt;" and sometimes twice
    /// to "<".
    private static let entities: [(entity: String, replacement: String)] = [
        ("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""),
        ("&#39;", "'"), ("&apos;", "'"), ("&mdash;", "—"), ("&ndash;", "–"),
        ("&amp;", "&")
    ]

    /// Strips markup from `html` and returns collapsed plain text.
    ///
    /// - Parameters:
    ///   - html: The raw article HTML.
    ///   - maxLength: Upper bound on the returned character count; the text is
    ///     truncated to bound the model's input size. Defaults to no limit.
    /// - Returns: Whitespace-collapsed, tag-free text (possibly empty).
    static func extract(from html: String, maxLength: Int = .max) -> String {
        // Clip the raw HTML up front so the regex passes scan a bounded window
        // rather than the whole document, which is then thrown away by the final
        // truncation anyway.
        let clipped = clippedRawHTML(html, maxLength: maxLength)
        let isClipped = clipped.utf8.count < html.utf8.count
        let text = plainText(from: clipped, maxLength: maxLength, isClipped: isClipped)

        // The clip is a heuristic: an article can open with more markup than the
        // window holds (a large inline <style>, an SVG, a data-URI image), which
        // leaves (almost) no text and made summarization fail with "empty
        // content" although the article has a body. Only in that case pay for a
        // pass over the whole document.
        guard isClipped, text.count < maxLength else {
            return text
        }
        return plainText(from: html, maxLength: maxLength, isClipped: false)
    }

    // MARK: - Private

    /// - Parameter isClipped: `true` when `html` was cut by the raw clip. Only
    ///   then are a trailing unterminated `<script>`/`<style>` or tag removed —
    ///   in a complete document a stray `<` is more likely sloppy text ("5 < 6")
    ///   than a cut tag, and removing up to the end would drop real text.
    private static func plainText(from html: String, maxLength: Int, isClipped: Bool) -> String {
        // Drop <script>/<style> bodies first so their contents don't leak into
        // the text once their tags are removed, then remove the remaining tags.
        var text = replacingMatches(scriptStyleRegex, in: html, with: " ")
        if isClipped {
            text = replacingMatches(unterminatedScriptStyleRegex, in: text, with: " ")
        }
        text = replacingMatches(tagRegex, in: text, with: " ")
        if isClipped {
            text = replacingMatches(unterminatedTagRegex, in: text, with: " ")
        }

        // Decode the handful of entities common in feed content.
        for (entity, replacement) in entities {
            text = text.replacingOccurrences(of: entity, with: replacement)
        }

        // Collapse runs of whitespace into single spaces and trim the edges.
        text = replacingMatches(whitespaceRegex, in: text, with: " ")
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        if text.count > maxLength {
            text = String(text.prefix(maxLength))
        }
        return text
    }

    private static func clippedRawHTML(_ html: String, maxLength: Int) -> String {
        guard maxLength != .max else {
            return html
        }
        let (cap, overflow) = maxLength.multipliedReportingOverflow(by: rawCharactersPerOutputCharacter)
        guard !overflow, html.count > cap else {
            return html
        }
        return String(html.prefix(cap))
    }

    private static func replacingMatches(_ regex: NSRegularExpression?,
                                         in string: String,
                                         with template: String) -> String {
        guard let regex else {
            return string
        }
        let range = NSRange(string.startIndex..., in: string)
        return regex.stringByReplacingMatches(in: string, options: [], range: range, withTemplate: template)
    }
}
