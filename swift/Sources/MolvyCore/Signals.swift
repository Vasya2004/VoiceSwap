import Accelerate
import Foundation

/// Peak and RMS level of a captured clip, in dBFS. Logged for every dictation so an
/// empty result can be told apart: a silent microphone versus speech that was not recognized.
public struct AudioLevelSummary: Equatable, Sendable {
    public let peakDBFS: Float
    public let rmsDBFS: Float

    /// Below this peak the microphone delivered (near) digital silence.
    public static let silencePeakDBFS: Float = -50

    public var isSilent: Bool { peakDBFS < Self.silencePeakDBFS }

    public var logDescription: String {
        String(format: "peak %.1f dBFS, rms %.1f dBFS", peakDBFS, rmsDBFS)
    }

    public init(peakDBFS: Float, rmsDBFS: Float) {
        self.peakDBFS = peakDBFS
        self.rmsDBFS = rmsDBFS
    }

    public static func measure(_ samples: [Float]) -> AudioLevelSummary {
        guard !samples.isEmpty else { return AudioLevelSummary(peakDBFS: -120, rmsDBFS: -120) }
        var peak: Float = 0
        var rms: Float = 0
        samples.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            vDSP_maxmgv(base, 1, &peak, vDSP_Length(buffer.count))
            vDSP_rmsqv(base, 1, &rms, vDSP_Length(buffer.count))
        }
        func decibels(_ value: Float) -> Float { max(-120, 20 * log10(max(value, 1e-6))) }
        return AudioLevelSummary(peakDBFS: decibels(peak), rmsDBFS: decibels(rms))
    }
}

// MARK: - Versions

public func parseSemver(_ s: String) -> [Int] {
    // Strip leading whitespace + 'v', split on '.', take leading
    // digit run from each chunk. Tolerant by design; "" returns []
    // which compares less than any real version.
    let trimmed = s.trimmingCharacters(in: .whitespaces)
        .drop(while: { $0 == "v" || $0 == "V" })
    return trimmed.split(separator: ".").map { chunk in
        var n = 0
        var seen = false
        for c in chunk {
            guard let d = c.wholeNumberValue else { break }
            let multiplied = n.multipliedReportingOverflow(by: 10)
            if multiplied.overflow { return Int.max }
            let added = multiplied.partialValue.addingReportingOverflow(d)
            if added.overflow { return Int.max }
            n = added.partialValue
            seen = true
        }
        return seen ? n : 0
    }
}

public func isNewer(_ candidate: String, than current: String) -> Bool {
    let a = parseSemver(candidate)
    let b = parseSemver(current)
    for i in 0..<max(a.count, b.count) {
        let x = i < a.count ? a[i] : 0
        let y = i < b.count ? b[i] : 0
        if x != y { return x > y }
    }
    return false
}
