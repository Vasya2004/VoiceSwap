import Foundation
import MolvyCore

/// The text pass every transcript goes through before it is pasted.
public func runTextPipelineChecks() throws {
    func expect<T: Equatable>(_ actual: T, _ expected: T, _ message: String) throws {
        if actual != expected { throw CheckFailure.failed("\(message): got \(actual), expected \(expected)") }
    }
    let rename = [TranscriptCorrection(source: "parakeet", replacement: "Molvy")]

    try expect(processedDictationText(rawTranscript: "  Um, parakeet is fast.  ", corrections: rename,
                                      removeFillerWords: true, removeFinalPeriod: false, replaceUnknownWithYo: true),
               DictationTextProcessingResult(text: "Molvy is fast.", appliedCorrectionCount: 1, removedFillerWordCount: 1),
               "Trim, apply corrections, then remove fillers")
    try expect(processedDictationText(rawTranscript: "Um, parakeet is fast.", corrections: rename,
                                      removeFillerWords: false, removeFinalPeriod: true, replaceUnknownWithYo: true).text,
               "Um, Molvy is fast", "Keep fillers when off; drop one final period")
    try expect(removingFinalPeriod(from: "Wait..."), "Wait...", "An ellipsis is not a final period")

    try expect(UnknownTokenRepair.apply(to: "<unk>лка, мо<UNK> и е<unk>. Потом <unk>жик.", replaceWithYo: true),
               "Ёлка, моё и её. Потом ёжик.", "Parakeet <unk> becomes ё, capitalised at sentence start")
    try expect(UnknownTokenRepair.apply(to: "Hello <unk> , world  <unk> !", replaceWithYo: false),
               "Hello, world!", "Without ё the token is removed and spacing tidied")

    try expect(FillerWordRemover.apply(to: "So, um, uh, yes.").text, "So, yes.", "Consecutive fillers collapse")
    try expect(FillerWordRemover.apply(to: "Her sum exercise is harder.").removedCount, 0,
               "Fillers only match whole words")
    try expect(FillerWordRemover.apply(to: "Ummm, hello.").text, "Hello.", "Elongated fillers are removed")

    try expect(TranscriptCorrector.apply(to: "Open the Para Keet app", corrections: [
        TranscriptCorrection(source: "para keet", replacement: "Parakeet")]).text,
               "Open the Parakeet app", "Corrections match case-insensitively across spaces")

    let normalized = normalizedTranscriptCorrections([
        TranscriptCorrection(source: "  Yeti   Nano  ", replacement: "  Blue mic  "),
        TranscriptCorrection(source: "yeti nano", replacement: "Yeti"),
        TranscriptCorrection(source: "", replacement: "x"),
        TranscriptCorrection(source: String(repeating: "a", count: MAX_TRANSCRIPT_CORRECTION_SOURCE_BYTES + 1),
                             replacement: "x"),
    ])
    try expect(normalized, [TranscriptCorrection(source: "yeti nano", replacement: "Yeti")],
               "Normalization trims, drops invalid entries and lets the later duplicate win")
    try expect(normalizedTranscriptCorrections((0..<(MAX_TRANSCRIPT_CORRECTIONS + 5)).map {
        TranscriptCorrection(source: "w\($0)", replacement: "x")
    }).count, MAX_TRANSCRIPT_CORRECTIONS, "The correction list is capped")
    try expect(utf8ClippedPrefix(String(repeating: "é", count: 5), maxBytes: 5), "éé",
               "Clipping never splits a character")

    try expect(mergedTranscriptCorrectionsForSync(
        base: [TranscriptCorrection(source: "shared", replacement: "old"),
               TranscriptCorrection(source: "removed locally", replacement: "old")],
        local: [TranscriptCorrection(source: "shared", replacement: "local")],
        remote: [TranscriptCorrection(source: "shared", replacement: "old"),
                 TranscriptCorrection(source: "removed locally", replacement: "old"),
                 TranscriptCorrection(source: "remote only", replacement: "remote")]),
               TranscriptCorrectionSyncMergeResult(
                corrections: [TranscriptCorrection(source: "shared", replacement: "local"),
                              TranscriptCorrection(source: "remote only", replacement: "remote")],
                conflictingSources: []),
               "Sync merge keeps local edits and deletes and adds remote entries")
    try expect(mergedTranscriptCorrectionsForSync(
        base: [TranscriptCorrection(source: "same", replacement: "old")],
        local: [TranscriptCorrection(source: "same", replacement: "local")],
        remote: [TranscriptCorrection(source: "same", replacement: "remote")]).conflictingSources,
               ["same"], "Sync merge reports entries both sides changed")
}

/// Audio level classification and version ordering.
public func runSignalChecks() throws {
    func expect(_ condition: Bool, _ message: String) throws {
        if !condition { throw CheckFailure.failed(message) }
    }
    try expect(AudioLevelSummary.measure([]).isSilent, "No samples is silence")
    try expect(AudioLevelSummary.measure([Float](repeating: 0.0005, count: 1600)).isSilent,
               "A -66 dBFS floor is a silent microphone")
    let speech = AudioLevelSummary.measure((0..<16_000).map { sinf(Float($0) * 0.05) * 0.3 })
    try expect(!speech.isSilent && abs(speech.peakDBFS - (-10.5)) < 0.2, "A 0.3 sine peaks near -10.5 dBFS")
    try expect(isNewer("0.3.10", than: "0.3.9"), "Versions compare numerically")
    try expect(!isNewer("0.3.6", than: "0.3.6") && !isNewer("v0.3.5", than: "0.3.6"), "Equal or older is not newer")
}
