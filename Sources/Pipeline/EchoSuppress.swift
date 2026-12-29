import AppKit
import AVFoundation
import Compression
import EventKit
import Foundation

// MARK: - transcript-level echo suppression (belt to the AEC's braces)
//
// The acoustic canceller attenuates the speaker→mic echo ~15-26 dB, but live engines still transcribe
// the residual: the far-end shows up again under the MIC speaker as an (often garbled) copy a moment
// later. Acoustic cancellation can't fully win that fight, so we also suppress at the TRANSCRIPT
// level: a mic line whose tokens are largely contained in a recent far-end line is an echo, not the
// user. One-directional (system audio can't contain the user's voice) and length-guarded so genuine
// short replies ("yes", "right") are never eaten.

/// Containment similarity of `a` in `b`: fraction of `a`'s unique tokens present in `b` (echo copies
/// are garbled SUBSETS of the far-end line, so containment beats symmetric Jaccard). Pure + testable.
func echoSimilarity(_ a: String, _ b: String) -> Double {
    func toks(_ s: String) -> Set<String> {
        Set(s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })
    }
    let ta = toks(a), tb = toks(b)
    guard !ta.isEmpty, !tb.isEmpty else { return 0 }
    return Double(ta.intersection(tb).count) / Double(ta.count)
}

/// Character bigram containment of `a` in `b` after stripping whitespace and punctuation.
/// Catches Korean/Japanese spacing variations ("이야기이기" vs "이야기 이기") that split tokens apart.
func echoCharBigramSimilarity(_ a: String, _ b: String) -> Double {
    func bigrams(_ s: String) -> Set<String> {
        let chars = Array(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
        guard chars.count >= 2 else { return [] }
        var out = Set<String>()
        out.reserveCapacity(chars.count - 1)
        for i in 0..<(chars.count - 1) {
            out.insert("\(chars[i])\(chars[i + 1])")
        }
        return out
    }
    let ba = bigrams(a), bb = bigrams(b)
    guard !ba.isEmpty, !bb.isEmpty else { return 0 }
    return Double(ba.intersection(bb).count) / Double(ba.count)
}

/// Is the MIC text most likely the far-end's echo? ≥ 4 tokens (protects genuine short replies) and
/// either ≥ 72% token containment or ≥ 78% character-bigram containment in the far-end text.
func isLikelyEcho(mine: String, theirs: String) -> Bool {
    let tokens = mine.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    return tokens.count >= 4
        && (echoSimilarity(mine, theirs) >= 0.72 || echoCharBigramSimilarity(mine, theirs) >= 0.78)
}

/// Drop mic-speaker lines that are echoes of nearby (±windowSec) far-end lines in a merged,
/// time-sorted transcript. Pools all nearby far-end text so a single mic line that merges two
/// consecutive far-end utterances is still caught. Pure + testable.
func suppressEchoLines(_ merged: [(start: Double, who: String, text: String)], mine: String,
                       windowSec: Double = 8) -> [(start: Double, who: String, text: String)] {
    merged.filter { line in
        guard line.who == mine else { return true }
        let nearbyTheirs = merged
            .filter { $0.who != mine && abs($0.start - line.start) <= windowSec }
            .map(\.text)
            .joined(separator: " ")
        guard !nearbyTheirs.isEmpty else { return true }
        return !isLikelyEcho(mine: line.text, theirs: nearbyTheirs)
    }
}
