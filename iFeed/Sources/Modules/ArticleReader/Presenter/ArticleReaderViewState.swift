//
//  ArticleReaderViewState.swift
//  iFeed
//
//  Created by Evgeny Karkan on 28.05.2026.
//  Copyright © 2026 Evgeny Karkan. All rights reserved.
//

import Foundation

struct ArticleReaderViewState {
    // MARK: - Properties
    let title: String
    let fullHTML: String
    let baseURL: URL?
    let isDarkMode: Bool
    let hasArticleURL: Bool
    let isSummarizationAvailable: Bool
    /// Syntax-highlighting script the view injects at document end, or
    /// `nil` when the article has no code (see `ReaderHTMLTemplate.highlightingScript(for:)`).
    let highlightingScript: String?

    // MARK: - Init
    init(title: String, fullHTML: String, baseURL: URL? = nil, isDarkMode: Bool,
         hasArticleURL: Bool, isSummarizationAvailable: Bool, highlightingScript: String? = nil) {
        self.title = title
        self.fullHTML = fullHTML
        self.baseURL = baseURL
        self.isDarkMode = isDarkMode
        self.hasArticleURL = hasArticleURL
        self.isSummarizationAvailable = isSummarizationAvailable
        self.highlightingScript = highlightingScript
    }
}
