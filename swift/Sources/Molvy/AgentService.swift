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

struct AgentRuntimeState: Codable, Equatable {
    var status: String
    var detail: String
    var updatedAt: TimeInterval
    var pid: Int32
    var isReady: Bool
    var isRecording: Bool
    var isTranscribing: Bool
    var speechModelReady: Bool
    var missingPermissions: [String]
    var hotkeyName: String
    var triggerMode: String
    var downloadProgressFraction: Double?
    var modelDownloadPhase: String?
    var modelDownloadedBytes: Int64?
    var modelDownloadTotalBytes: Int64?
    var modelDownloadBytesPerSecond: Double?
    var modelDownloadEstimatedSecondsRemaining: Double?
    var modelDownloadProgressUpdatedAt: TimeInterval?
}

enum AgentRuntimeStateStore {
    static var url: URL {
        (try? molvyApplicationSupportDirectory()
            .appendingPathComponent(AGENT_STATUS_FILE_NAME)) ??
        FileManager.default.temporaryDirectory.appendingPathComponent(AGENT_STATUS_FILE_NAME)
    }

    static func write(_ state: AgentRuntimeState) {
        do {
            let data = try JSONEncoder().encode(state)
            try data.write(to: url, options: [.atomic])
        } catch {
            log("agent state write failed: \(error.localizedDescription)")
        }
    }

    static func read() -> AgentRuntimeState? {
        do {
            let data = try Data(contentsOf: url)
            return try JSONDecoder().decode(AgentRuntimeState.self, from: data)
        } catch {
            return nil
        }
    }
}

enum MolvyControlPanelRegistry {
    static var url: URL {
        (try? molvyApplicationSupportDirectory()
            .appendingPathComponent(CONTROL_PANEL_PID_FILE_NAME)) ??
        FileManager.default.temporaryDirectory.appendingPathComponent(CONTROL_PANEL_PID_FILE_NAME)
    }

    @MainActor
    static func activateExistingPanelIfPresent() -> Bool {
        guard let pid = currentPanelPID() else {
            return false
        }
        if let app = NSRunningApplication(processIdentifier: pid) {
            app.activate(options: [.activateAllWindows])
            return true
        }
        return false
    }

    static func claimCurrentPanel() -> Bool {
        for _ in 0..<2 {
            let fd = Darwin.open(
                url.path,
                O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW,
                mode_t(S_IRUSR | S_IWUSR)
            )
            if fd >= 0 {
                do {
                    try writeAllData(Data("\(getpid())\n".utf8), to: fd)
                    guard Darwin.close(fd) == 0 else {
                        _ = Darwin.unlink(url.path)
                        log("control panel pid close failed")
                        return false
                    }
                    return true
                } catch {
                    _ = Darwin.close(fd)
                    _ = Darwin.unlink(url.path)
                    log("control panel pid write failed: \(error.localizedDescription)")
                    return false
                }
            }

            guard errno == EEXIST else {
                log("control panel pid claim failed: \(currentPOSIXError().localizedDescription)")
                return false
            }
            if currentPanelPID() != nil {
                return false
            }
            _ = Darwin.unlink(url.path)
        }
        return false
    }

    static func clearCurrentPanel() {
        guard let raw = try? String(contentsOf: url, encoding: .utf8),
              let pid = Int32(raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              pid == getpid() else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private static func currentPanelPID() -> Int32? {
        guard let raw = try? String(contentsOf: url, encoding: .utf8),
              let pid = Int32(raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              pid > 0,
              pid != getpid(),
              processIsAlive(pid: pid) else {
            return nil
        }
        return pid
    }

    private static func processIsAlive(pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }
}

struct ProcessRunResult {
    let status: Int32
    let output: String
}

final class ProcessOutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func set(_ value: Data) { lock.lock(); data = value; lock.unlock() }
    func get() -> Data { lock.lock(); defer { lock.unlock() }; return data }
}

enum MolvyAgentService {
    static var launchAgentURL: URL {
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        return directory.appendingPathComponent("\(AGENT_LABEL).plist")
    }

    static var launchDomain: String { "gui/\(getuid())" }
    static var launchService: String { "\(launchDomain)/\(AGENT_LABEL)" }

    static func agentExecutablePath() -> String {
        Bundle.main.executablePath ??
        "\(INSTALLED_APP_BUNDLE_PATH)/Contents/MacOS/Molvy"
    }

    static func installAndStart() throws {
        try writeLaunchAgentPlist()
        _ = runLaunchctl(["bootstrap", launchDomain, launchAgentURL.path])
        _ = runLaunchctl(["enable", launchService])
        if isAgentRunning() {
            return
        }
        // Never use `kickstart -k` here: opening the control panel while
        // CoreML is still loading must not kill the healthy agent and make
        // Neural Engine preparation start over.
        let kick = runLaunchctl(["kickstart", launchService])
        if kick.status != 0 && !isAgentRunning() {
            throw NSError(domain: "MolvyAgentService",
                          code: Int(kick.status),
                          userInfo: [NSLocalizedDescriptionKey: kick.output])
        }
    }

    static func restart() throws {
        stop()
        Thread.sleep(forTimeInterval: 0.35)
        try installAndStart()
    }

    static func stop() {
        _ = runLaunchctl(["bootout", launchDomain, launchAgentURL.path])
        terminateAgentProcesses()
        try? FileManager.default.removeItem(at: launchAgentURL)
        writeStoppedState()
    }

    static func isAgentRunning() -> Bool {
        // A saved PID may have been reused by an unrelated process after a restart.
        !agentProcessIDs().isEmpty
    }

    static func isAgentLoadedOrRunning() -> Bool {
        isAgentRunning() || runLaunchctl(["print", launchService]).status == 0
    }

    /// `-a`: macOS pgrep otherwise hides its caller's ancestors, and the
    /// control panel is usually launched as a child of the agent itself.
    static func agentProcessLookupArguments(executablePath: String) -> [String] {
        ["-a", "-f", "^\(NSRegularExpression.escapedPattern(for: executablePath)) \(AGENT_ARGUMENT)$"]
    }

    static func agentProcessIDs() -> [Int32] {
        let result = run("/usr/bin/pgrep",
                         agentProcessLookupArguments(executablePath: agentExecutablePath()),
                         timeout: 5)
        guard result.status == 0 else { return [] }
        return result.output
            .split(whereSeparator: \.isNewline)
            .compactMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            .filter { $0 != getpid() }
    }

    private static func writeLaunchAgentPlist() throws {
        let directory = launchAgentURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory,
                                                withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])

        let logPath = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/Molvy-agent.launchd.log").path
        Logger.trimLaunchdLog(at: logPath)
        let plist: [String: Any] = [
            "Label": AGENT_LABEL,
            "ProgramArguments": [agentExecutablePath(), AGENT_ARGUMENT],
            "RunAtLoad": true,
            "KeepAlive": true,
            "ProcessType": "Interactive",
            "StandardOutPath": logPath,
            "StandardErrorPath": logPath,
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist,
                                                      format: .xml,
                                                      options: 0)
        try data.write(to: launchAgentURL, options: [.atomic])
    }

    private static func terminateAgentProcesses() {
        for pid in agentProcessIDs() {
            kill(pid, SIGTERM)
        }
    }

    private static func processIsAlive(pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    private static func writeStoppedState() {
        AgentRuntimeStateStore.write(
            AgentRuntimeState(status: "stopped",
                              detail: "Dictation service is stopped.",
                              updatedAt: Date().timeIntervalSince1970,
                              pid: 0,
                              isReady: false,
                              isRecording: false,
                              isTranscribing: false,
                              speechModelReady: false,
                              missingPermissions: [],
                              hotkeyName: Settings.shared.configuredHotkey.name,
                              triggerMode: Settings.shared.triggerMode.rawValue)
        )
    }

    private static func runLaunchctl(_ arguments: [String]) -> ProcessRunResult {
        run("/bin/launchctl", arguments, timeout: 10)
    }

    /// Runs a helper tool without blocking forever: output is drained while the
    /// tool runs (a full pipe cannot deadlock it) and a hung tool is terminated.
    @discardableResult
    static func run(_ executable: String, _ arguments: [String],
                    timeout: TimeInterval? = nil) -> ProcessRunResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        let output = ProcessOutputCollector()
        let drained = DispatchSemaphore(value: 0)
        do {
            try process.run()
        } catch {
            return ProcessRunResult(status: 127, output: error.localizedDescription)
        }
        DispatchQueue.global(qos: .userInitiated).async {
            output.set(pipe.fileHandleForReading.readDataToEndOfFile())
            drained.signal()
        }
        let deadline: DispatchTime = timeout.map { .now() + $0 } ?? .distantFuture
        if exited.wait(timeout: deadline) == .timedOut {
            process.terminate()
            if exited.wait(timeout: .now() + 1) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                _ = exited.wait(timeout: .now() + 1)
            }
            _ = drained.wait(timeout: .now() + 1)
            let name = URL(fileURLWithPath: executable).lastPathComponent
            log("\(name) \(arguments.first ?? "") timed out after \(Int(timeout ?? 0)) s")
            return ProcessRunResult(status: 124, output: "\(name) timed out")
        }
        _ = drained.wait(timeout: .now() + 2)
        return ProcessRunResult(status: process.terminationStatus,
                                output: String(data: output.get(), encoding: .utf8) ?? "")
    }
}

func privacySafeLogPath(_ path: String) -> String {
    privacySafeLogPath(URL(fileURLWithPath: path))
}

func privacySafeLogPath(_ url: URL) -> String {
    let name = url.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
    return name.isEmpty || name == "/" ? "<local path>" : name
}

func privacySafeBundlePath(_ path: String) -> String {
    switch path {
    case "/Applications/Molvy.app", "/tmp/Molvy-dev.app":
        return path
    default:
        return privacySafeLogPath(path)
    }
}

let PRIVATE_LOG_FILE_MODE = mode_t(S_IRUSR | S_IWUSR)
let PRIVATE_HELPER_FILE_MODE = mode_t(S_IRUSR | S_IWUSR)

func appendPrivateLogData(_ data: Data, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                            withIntermediateDirectories: true)
    let flags = O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC | O_NOFOLLOW
    let fd = Darwin.open(url.path, flags, PRIVATE_LOG_FILE_MODE)
    guard fd >= 0 else { throw currentPOSIXError() }
    defer { _ = Darwin.close(fd) }

    try validateSingleLinkRegularFileDescriptor(fd)

    guard Darwin.fchmod(fd, PRIVATE_LOG_FILE_MODE) == 0 else {
        throw currentPOSIXError()
    }

    try writeAllData(data, to: fd)
}

func validateSingleLinkRegularFileDescriptor(_ fd: Int32) throws {
    var st = stat()
    guard Darwin.fstat(fd, &st) == 0 else {
        throw currentPOSIXError()
    }
    guard (st.st_mode & S_IFMT) == S_IFREG else {
        throw posixError(EFTYPE)
    }
    guard st.st_nlink == 1 else {
        throw posixError(EMLINK)
    }
}

func writeAllData(_ data: Data, to fd: Int32) throws {
    try data.withUnsafeBytes { rawBuffer in
        guard let base = rawBuffer.baseAddress else { return }
        var offset = 0
        while offset < rawBuffer.count {
            let written = Darwin.write(fd,
                                       base.advanced(by: offset),
                                       rawBuffer.count - offset)
            if written < 0 {
                if errno == EINTR { continue }
                throw currentPOSIXError()
            }
            guard written > 0 else { throw POSIXError(.EIO) }
            offset += written
        }
    }
}

func currentPOSIXError() -> POSIXError {
    POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
}

func posixError(_ code: Int32) -> POSIXError {
    POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
}

extension ISO8601DateFormatter {
    static let timeOnly: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()
}
