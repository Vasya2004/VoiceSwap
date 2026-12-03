import MolvyCore
import AppKit
import AVFoundation
import AudioToolbox
import Foundation
import CoreGraphics
import CryptoKit
import Darwin
import ApplicationServices
import FluidAudio
import IOKit
import QuartzCore
import Security
import ServiceManagement
import UniformTypeIdentifiers

// MARK: - Logger
//
// All output goes to stderr (line-buffered, so we don't lose lines
// across an abrupt exit) and to ~/Library/Logs/Molvy.log.

final class Logger: @unchecked Sendable {
    static let shared = Logger()
    /// Above this size the log is moved to `Molvy.log.1` (one generation is kept).
    static let rotationBytes: UInt64 = 1024 * 1024
    private let url: URL
    private let q = DispatchQueue(label: "MolvyLogger")
    /// Under launchd stderr goes to Molvy-agent.launchd.log, so echoing every line there
    /// would keep a second, unrotated copy of the log. Echo only to a terminal.
    private let echoToStandardError = isatty(STDERR_FILENO) != 0
    private var writesSinceSizeCheck = 0

    var fileURL: URL { url }

    init() {
        let logs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs", isDirectory: true)
        // Self-tests keep their noise out of the log people attach to bug reports.
        if CommandLine.arguments.dropFirst().first == "--self-test" {
            url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Molvy-self-test.log")
        } else {
            url = logs.appendingPathComponent("Molvy.log")
        }
    }

    func log(_ msg: String) {
        let stamp = ISO8601DateFormatter.timeOnly.string(from: Date())
        let line = "[\(stamp)] \(msg)\n"
        let data = Data(line.utf8)
        if echoToStandardError { FileHandle.standardError.write(data) }
        q.async { [self] in
            do {
                rotateIfNeeded()
                try appendPrivateLogData(data, to: url)
            } catch {
                let fallback = "Logger: file write failed: \(error.localizedDescription)\n"
                FileHandle.standardError.write(Data(fallback.utf8))
            }
        }
    }

    private func rotateIfNeeded() {
        writesSinceSizeCheck += 1
        guard writesSinceSizeCheck >= 50 || writesSinceSizeCheck == 1 else { return }
        writesSinceSizeCheck = 1
        let fm = FileManager.default
        guard let size = (try? fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.uint64Value,
              size > Self.rotationBytes else { return }
        let previous = url.appendingPathExtension("1")
        try? fm.removeItem(at: previous)
        try? fm.moveItem(at: url, to: previous)
    }

    /// The launchd log only receives crash output now; keep it private and bounded.
    static func trimLaunchdLog(at path: String) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else { return }
        chmod(path, 0o600)
        if let size = (try? fm.attributesOfItem(atPath: path)[.size] as? NSNumber)?.uint64Value,
           size > rotationBytes {
            truncate(path, 0)
        }
    }
}

func log(_ msg: String) { Logger.shared.log(msg) }

func molvyApplicationSupportDirectory() throws -> URL {
    let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(APP_SUPPORT_DIR_NAME, isDirectory: true)
    try FileManager.default.createDirectory(at: url,
                                            withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
    return url
}
