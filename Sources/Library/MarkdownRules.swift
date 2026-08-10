import Foundation

// MARK: - the markdown contract, shared by the renderer and the exporters

/// What the app agrees markdown MEANS — the caps and gates paid for by real incidents, plus the
/// link allowlist. The attributed-string renderer that used to live here retired with W3
/// (DESIGN-webview-ui.md §5): `WebDetail` renders documents now, and these rules are the one
/// place both it and `TranscriptExport` read from, so the two can never drift apart.
enum MarkdownRules {
    /// A preview, not an editor: past this many characters a document renders as plain text
    /// (styling a megabyte file beachballs the window; real documents are tens of KB).
    static let renderCap = 400_000

    /// A single line longer than this skips inline styling: the link alternation backtracks
    /// quadratically on pathological bracket floods (measured: 33 s at 40k chars), and no real
    /// document has a 4k-char LINE that needs styling.
    static let inlineLineCap = 4000

    /// The |---|:---:|---| row. Every cell is dashes with optional alignment colons.
    static func isTableSeparator(_ s: String) -> Bool {
        let cells = parseTableRow(s)
        return !cells.isEmpty && cells.allSatisfy { c in
            c.contains("-") && c.allSatisfy { "-:".contains($0) }
        }
    }

    /// "| a | b |" → ["a", "b"] (outer pipes optional, cells trimmed).
    static func parseTableRow(_ s: String) -> [String] {
        var t = s
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|") { t.removeLast() }
        return t.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// A markdown link becomes clickable only when it resolves to something safe to hand to
    /// NSWorkspace: web/mail schemes, or a path relative to the document (the transcript's audio
    /// link). Anything else — unknown schemes, unparseable URLs — renders as plain text.
    /// `macrec-seek:`/`macrec-check:` are deliberately absent: only the renderer mints those, so a
    /// document's own link to one stays inert text.
    static func resolveLink(_ raw: String, baseURL: URL? = nil) -> URL? {
        if let url = URL(string: raw), let scheme = url.scheme?.lowercased() {
            return ["http", "https", "mailto", "obsidian", "file"].contains(scheme) ? url : nil
        }
        guard let base = baseURL else { return nil }
        return URL(string: raw, relativeTo: base)?.absoluteURL.standardized   // resolve the ../ hops
    }
}
