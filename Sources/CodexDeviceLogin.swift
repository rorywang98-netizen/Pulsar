import AppKit
import Combine
import CoreImage
import Foundation
import SwiftUI

// MARK: - Device Code Prompt

/// Verification link + one-time code printed by "codex login --device-auth".
/// Held in memory only: never logged, persisted, or exported.
public struct CodexDeviceCodePrompt: Equatable, Sendable {
    public let verificationURL: URL
    public let userCode: String
    public let issuedAt: Date
    public let expiresAt: Date

    public init(
        verificationURL: URL,
        userCode: String,
        issuedAt: Date,
        lifetimeSeconds: TimeInterval = CodexDeviceAuthParser.codeLifetimeSeconds
    ) {
        self.verificationURL = verificationURL
        self.userCode = userCode
        self.issuedAt = issuedAt
        self.expiresAt = issuedAt.addingTimeInterval(lifetimeSeconds)
    }

    public func remainingSeconds(at now: Date) -> Int {
        max(0, Int(expiresAt.timeIntervalSince(now).rounded(.up)))
    }
}

// MARK: - Output Parser

public enum CodexDeviceAuthParser {
    public static let defaultVerificationURLString = "https://auth.openai.com/codex/device"
    public static let allowedVerificationHost = "auth.openai.com"
    public static let securitySettingsURL = URL(string: "https://chatgpt.com/settings/security")!
    /// One-time codes printed by the CLI are valid for 15 minutes.
    public static let codeLifetimeSeconds: TimeInterval = 15 * 60
    /// Whole device-code login budget: code lifetime + 30 s grace.
    public static let loginTimeoutSeconds: TimeInterval = 15 * 60 + 30
    /// Give up (and suggest enabling device code login / browser fallback) when no code appears in time.
    public static let codeEmissionTimeoutSeconds: TimeInterval = 90
    public static let maxCapturedOutputBytes = 64 * 1024

    private static let codePattern = "^[A-Z0-9]{3,8}(?:-[A-Z0-9]{3,8}){1,3}$"

    /// Removes ANSI CSI / OSC / single-character escape sequences and normalizes line endings.
    public static func stripANSI(_ text: String) -> String {
        var s = text
        s = s.replacingOccurrences(of: "\u{1B}\\][^\u{07}\u{1B}]*(?:\u{07}|\u{1B}\\\\)", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "\u{1B}\\[[0-?]*[ -/]*[@-~]", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "\u{1B}[@-_]", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "\r\n", with: "\n")
        s = s.replacingOccurrences(of: "\r", with: "\n")
        return s
    }

    /// First HTTPS link on auth.openai.com whose path mentions "device". Other hosts are ignored.
    public static func verificationURL(in text: String) -> URL? {
        let clean = stripANSI(text)
        let pattern = "https://[A-Za-z0-9.-]+/[A-Za-z0-9._~/?#=&%+-]*"
        var searchRange = clean.startIndex..<clean.endIndex
        while let range = clean.range(of: pattern, options: .regularExpression, range: searchRange) {
            var raw = String(clean[range])
            while let last = raw.last, ".,;:)]".contains(last) {
                raw.removeLast()
            }
            if let url = URL(string: raw),
               url.scheme == "https",
               url.host?.lowercased() == allowedVerificationHost,
               url.path.lowercased().contains("device") {
                return url
            }
            searchRange = range.upperBound..<clean.endIndex
        }
        return nil
    }

    /// The one-time code: the code-shaped line after the "one-time code" hint (or after its colon),
    /// falling back to the first line that is exactly code-shaped (e.g. ABCD-12345).
    public static func userCode(in text: String) -> String? {
        let lines = stripANSI(text)
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        func isCode(_ candidate: String) -> Bool {
            candidate.range(of: codePattern, options: .regularExpression) != nil
        }

        for (index, line) in lines.enumerated() {
            let lower = line.lowercased()
            guard lower.contains("one-time code")
                || lower.contains("enter this code")
                || lower.contains("enter the code")
                || lower.contains("user code") else { continue }

            if let colon = line.lastIndex(of: ":") {
                let tail = line[line.index(after: colon)...]
                    .trimmingCharacters(in: .whitespaces)
                    .uppercased()
                if isCode(tail) { return tail }
            }
            var inspected = 0
            for next in lines[(index + 1)...] where !next.isEmpty {
                let candidate = next.uppercased()
                if isCode(candidate) { return candidate }
                inspected += 1
                if inspected >= 3 { break }
            }
        }
        return lines.first(where: isCode)
    }

    public static func prompt(from text: String, now: Date = Date()) -> CodexDeviceCodePrompt? {
        guard let code = userCode(in: text) else { return nil }
        let url = verificationURL(in: text) ?? URL(string: defaultVerificationURLString)!
        return CodexDeviceCodePrompt(verificationURL: url, userCode: code, issuedAt: now)
    }

    public static func indicatesDeviceAuthDisabled(_ text: String) -> Bool {
        let lower = stripANSI(text).lowercased()
        if lower.contains("device code login is not enabled") { return true }
        if lower.contains("device code authentication is not enabled") { return true }
        return lower.contains("device") && lower.contains("not enabled")
    }
}

// MARK: - Errors

public enum CodexDeviceLoginError: Error, LocalizedError, Equatable {
    case cancelled
    case deviceAuthDisabled
    case codeNotReceived(exitCode: Int32?)

    public var errorDescription: String? {
        switch self {
        case .cancelled:
            return "已取消 Codex 设备码登录"
        case .deviceAuthDisabled:
            return "该账号尚未开启设备码登录。请在 ChatGPT「设置 → 安全」最底部开启（团队账号需管理员开启），或改用浏览器登录"
        case .codeNotReceived(let exitCode):
            let suffix = exitCode.map { "（exit=\($0)）" } ?? ""
            return "未收到 Codex 一次性码\(suffix)。请确认已在 ChatGPT「设置 → 安全」开启设备码登录，或改用浏览器登录"
        }
    }

    public var suggestsBrowserFallback: Bool {
        self != .cancelled
    }
}

// MARK: - Cancellation Handle

/// Thread-safe handle that keeps the running "codex login" process so the UI can terminate it.
public final class CodexLoginCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    public init() {}

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        let running = process
        lock.unlock()
        if let running, running.isRunning {
            running.terminate()
        }
    }

    /// Returns false when already cancelled; the caller must not start the process.
    func attach(_ proc: Process) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        process = proc
        return !cancelled
    }

    func detach() {
        lock.lock()
        process = nil
        lock.unlock()
    }
}

/// Bounded in-memory capture of CLI output. Only parsed, never logged.
final class CodexLoginOutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private var version = 0
    private let limit: Int

    init(limit: Int = CodexDeviceAuthParser.maxCapturedOutputBytes) {
        self.limit = limit
    }

    func append(_ chunk: Data) {
        lock.lock()
        defer { lock.unlock() }
        guard data.count < limit else { return }
        data.append(chunk.prefix(limit - data.count))
        version += 1
    }

    func snapshot() -> (text: String, version: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (String(decoding: data, as: UTF8.self), version)
    }
}

// MARK: - Isolated Login Runner

public enum CodexIsolatedLoginRunner {
    public struct Outcome: Equatable, Sendable {
        public let exitCode: Int32
        public let promptDelivered: Bool
    }

    /// Runs "codex login" in the caller-provided isolated environment.
    /// - Browser mode (captureDeviceCode == false): stdout/stderr go to /dev/null.
    /// - Device mode: output is piped into memory, ANSI-stripped and parsed for link + code only.
    public static func run(
        binaryURL: URL,
        arguments: [String],
        environment: [String: String],
        timeoutSeconds: TimeInterval,
        timeoutMessage: String,
        captureDeviceCode: Bool,
        codeEmissionTimeoutSeconds: TimeInterval? = nil,
        cancellation: CodexLoginCancellation? = nil,
        onPrompt: (@Sendable (CodexDeviceCodePrompt) -> Void)? = nil
    ) async throws -> Outcome {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let outcome = try runBlocking(
                        binaryURL: binaryURL,
                        arguments: arguments,
                        environment: environment,
                        timeoutSeconds: timeoutSeconds,
                        timeoutMessage: timeoutMessage,
                        captureDeviceCode: captureDeviceCode,
                        codeEmissionTimeoutSeconds: codeEmissionTimeoutSeconds,
                        cancellation: cancellation,
                        onPrompt: onPrompt
                    )
                    continuation.resume(returning: outcome)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private static func runBlocking(
        binaryURL: URL,
        arguments: [String],
        environment: [String: String],
        timeoutSeconds: TimeInterval,
        timeoutMessage: String,
        captureDeviceCode: Bool,
        codeEmissionTimeoutSeconds: TimeInterval?,
        cancellation: CodexLoginCancellation?,
        onPrompt: (@Sendable (CodexDeviceCodePrompt) -> Void)?
    ) throws -> Outcome {
        let proc = Process()
        proc.executableURL = binaryURL
        proc.arguments = arguments
        proc.environment = environment
        proc.standardInput = FileHandle.nullDevice

        let buffer = CodexLoginOutputBuffer()
        var pipe: Pipe?
        if captureDeviceCode {
            let outputPipe = Pipe()
            outputPipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                } else {
                    buffer.append(chunk)
                }
            }
            proc.standardOutput = outputPipe
            proc.standardError = outputPipe
            pipe = outputPipe
        } else {
            // Never echo stdout/stderr (prevents accidental secret leaks).
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
        }

        defer {
            pipe?.fileHandleForReading.readabilityHandler = nil
            try? pipe?.fileHandleForReading.close()
            cancellation?.detach()
        }

        if let cancellation, !cancellation.attach(proc) {
            throw CodexDeviceLoginError.cancelled
        }

        do {
            try proc.run()
        } catch {
            throw ProviderAdapterError.operationFailed("启动 codex login 失败")
        }
        try? pipe?.fileHandleForWriting.close()

        if cancellation?.isCancelled == true, proc.isRunning {
            proc.terminate()
        }

        let start = Date()
        let deadline = start.addingTimeInterval(timeoutSeconds)
        var promptDelivered = false
        var lastVersion = -1
        var failure: Error?

        func scan() {
            let snap = buffer.snapshot()
            guard snap.version != lastVersion else { return }
            lastVersion = snap.version
            if !promptDelivered, let prompt = CodexDeviceAuthParser.prompt(from: snap.text) {
                promptDelivered = true
                onPrompt?(prompt)
            }
            if !promptDelivered, CodexDeviceAuthParser.indicatesDeviceAuthDisabled(snap.text) {
                failure = CodexDeviceLoginError.deviceAuthDisabled
            }
        }

        while proc.isRunning {
            if cancellation?.isCancelled == true { break }
            if captureDeviceCode {
                scan()
                if failure != nil { break }
                if !promptDelivered,
                   let limit = codeEmissionTimeoutSeconds,
                   Date().timeIntervalSince(start) >= limit {
                    failure = CodexDeviceLoginError.codeNotReceived(exitCode: nil)
                    break
                }
            }
            if Date() >= deadline {
                failure = ProviderAdapterError.operationFailed(timeoutMessage)
                break
            }
            Thread.sleep(forTimeInterval: 0.1)
        }

        if proc.isRunning {
            terminateAndWait(proc)
        }
        if cancellation?.isCancelled == true {
            throw CodexDeviceLoginError.cancelled
        }
        if let failure {
            throw failure
        }

        if captureDeviceCode {
            // Bounded drain of the final bytes delivered by the readability handler.
            var stableRounds = 0
            var previous = buffer.snapshot().version
            for _ in 0..<10 where stableRounds < 2 {
                Thread.sleep(forTimeInterval: 0.05)
                let current = buffer.snapshot().version
                stableRounds = current == previous ? stableRounds + 1 : 0
                previous = current
            }
            scan()
            if !promptDelivered {
                if CodexDeviceAuthParser.indicatesDeviceAuthDisabled(buffer.snapshot().text) {
                    throw CodexDeviceLoginError.deviceAuthDisabled
                }
                if proc.terminationStatus != 0 {
                    throw CodexDeviceLoginError.codeNotReceived(exitCode: proc.terminationStatus)
                }
            }
        }

        return Outcome(exitCode: proc.terminationStatus, promptDelivered: promptDelivered)
    }

    private static func terminateAndWait(_ proc: Process) {
        proc.terminate()
        let grace = Date().addingTimeInterval(2.0)
        while proc.isRunning && Date() < grace {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if proc.isRunning {
            kill(proc.processIdentifier, SIGKILL)
            let hardDeadline = Date().addingTimeInterval(1.0)
            while proc.isRunning && Date() < hardDeadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
        }
    }
}

// MARK: - QR Code

public enum CodexDeviceQRCode {
    public static func cgImage(for string: String, scale: CGFloat = 8) -> CGImage? {
        guard let data = string.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return CIContext().createCGImage(scaled, from: scaled.extent)
    }
}

// MARK: - UI State

public enum CodexDeviceLoginPhase: Equatable {
    case waitingForCode
    case codeReady(CodexDeviceCodePrompt)
    case succeeded
    case failed(message: String, suggestsBrowserFallback: Bool)
    case cancelled

    public var isInProgress: Bool {
        switch self {
        case .waitingForCode, .codeReady:
            return true
        case .succeeded, .failed, .cancelled:
            return false
        }
    }
}

// MARK: - Standalone Window

/// Standalone floating window (not the transient popover, which closes on focus loss).
@MainActor
final class CodexDeviceLoginWindowController: NSObject, NSWindowDelegate {
    private let store: AppStore
    private var window: NSWindow?
    private var cancellable: AnyCancellable?

    init(store: AppStore) {
        self.store = store
        super.init()
        cancellable = store.$codexDeviceLoginPhase
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] phase in
                Task { @MainActor [weak self] in
                    self?.apply(phase)
                }
            }
    }

    private func apply(_ phase: CodexDeviceLoginPhase?) {
        guard let phase else {
            closeWindow()
            return
        }
        let target = window ?? makeWindow()
        if phase == .waitingForCode || !target.isVisible {
            NSApp.activate(ignoringOtherApps: true)
            target.makeKeyAndOrderFront(nil)
        } else {
            target.orderFrontRegardless()
        }
    }

    private func makeWindow() -> NSWindow {
        let hosting = NSHostingController(rootView: CodexDeviceLoginView(store: store))
        hosting.sizingOptions = [.preferredContentSize]
        let newWindow = NSWindow(contentViewController: hosting)
        newWindow.styleMask = [.titled, .closable]
        newWindow.title = "Pulsar · 添加 Codex 账号"
        newWindow.isReleasedWhenClosed = false
        newWindow.level = .floating
        newWindow.appearance = NSApp.appearance
        newWindow.delegate = self
        newWindow.center()
        window = newWindow
        return newWindow
    }

    private func closeWindow() {
        guard let current = window else { return }
        window = nil
        current.delegate = nil
        current.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        window = nil
        store.dismissCodexDeviceLogin()
    }
}

struct CodexDeviceLoginView: View {
    @ObservedObject var store: AppStore
    @State private var now = Date()
    @State private var copiedItem: String?
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "key.viewfinder")
                    .font(.system(size: 18, weight: .semibold))
                Text("用设备码添加 Codex 账号")
                    .font(.system(size: 15, weight: .semibold))
            }
            content
        }
        .padding(20)
        .frame(width: 440, alignment: .topLeading)
        .onReceive(ticker) { now = $0 }
    }

    @ViewBuilder
    private var content: some View {
        switch store.codexDeviceLoginPhase {
        case .none:
            EmptyView()
        case .some(.waitingForCode):
            waitingView
        case .some(.codeReady(let prompt)):
            codeView(prompt)
        case .some(.succeeded):
            resultView(symbol: "checkmark.circle.fill", tint: .green, title: "已添加 Codex 账号", detail: "账号已登记，可在菜单栏账号列表中查看。")
        case .some(.failed(let message, let fallback)):
            failureView(message: message, showFallback: fallback)
        case .some(.cancelled):
            resultView(symbol: "xmark.circle", tint: .secondary, title: "已取消", detail: "未添加账号，临时登录目录已清理。")
        }
    }

    private var waitingView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("正在向 OpenAI 申请一次性码…")
                    .font(.system(size: 12))
            }
            reminder
            HStack {
                Spacer()
                Button("取消") { store.cancelCodexDeviceLogin() }
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    private func codeView(_ prompt: CodexDeviceCodePrompt) -> some View {
        let remaining = prompt.remainingSeconds(at: now)
        let link = prompt.verificationURL.absoluteString
        return VStack(alignment: .leading, spacing: 12) {
            Text("1. 在浏览器打开链接（也可用手机扫码）")
                .font(.system(size: 12, weight: .semibold))
            HStack(alignment: .top, spacing: 14) {
                qrImage(link)
                VStack(alignment: .leading, spacing: 8) {
                    Text(link)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .lineLimit(2)
                    Button {
                        copy(link, tag: "link")
                    } label: {
                        Label(copiedItem == "link" ? "已复制" : "复制链接", systemImage: "doc.on.doc")
                    }
                    Button {
                        NSWorkspace.shared.open(prompt.verificationURL)
                    } label: {
                        Label("在浏览器打开", systemImage: "safari")
                    }
                }
            }
            Text("2. 输入一次性码")
                .font(.system(size: 12, weight: .semibold))
            HStack(spacing: 12) {
                Text(prompt.userCode)
                    .font(.system(size: 30, weight: .bold, design: .monospaced))
                    .textSelection(.enabled)
                Button {
                    copy(prompt.userCode, tag: "code")
                } label: {
                    Label(copiedItem == "code" ? "已复制" : "复制码", systemImage: "doc.on.doc")
                }
            }
            HStack(spacing: 6) {
                Image(systemName: "timer")
                Text(remaining > 0
                     ? "剩余 \(Self.clock(remaining))，授权完成后这里会自动更新"
                     : "一次性码已过期，请取消后重新添加")
            }
            .font(.system(size: 11))
            .foregroundColor(remaining > 0 ? .secondary : .red)
            reminder
            HStack {
                Spacer()
                Button("取消") { store.cancelCodexDeviceLogin() }
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    private var reminder: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("只输入本机显示的码。不要输入别人发来的码，也不要把码告诉任何人。", systemImage: "exclamationmark.shield.fill")
                .font(.system(size: 11))
                .foregroundColor(.orange)
            Text("首次使用需在 ChatGPT「设置 → 安全」最底部开启设备码登录。")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
        }
    }

    private func failureView(message: String, showFallback: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundColor(.red)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if showFallback {
                    Button("打开 ChatGPT 安全设置") {
                        NSWorkspace.shared.open(CodexDeviceAuthParser.securitySettingsURL)
                    }
                    Button("改用浏览器登录") {
                        Task { await store.retryCodexAddWithBrowserLogin() }
                    }
                    .buttonStyle(.borderedProminent)
                }
                Spacer()
                Button("关闭") { store.dismissCodexDeviceLogin() }
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    private func resultView(symbol: String, tint: Color, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(tint)
            Text(detail)
                .font(.system(size: 12))
                .foregroundColor(.secondary)
            HStack {
                Spacer()
                Button("关闭") { store.dismissCodexDeviceLogin() }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    @ViewBuilder
    private func qrImage(_ text: String) -> some View {
        if let image = CodexDeviceQRCode.cgImage(for: text) {
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .frame(width: 120, height: 120)
                .padding(6)
                .background(Color.white)
                .cornerRadius(6)
        }
    }

    private func copy(_ value: String, tag: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(value, forType: .string)
        copiedItem = tag
    }

    static func clock(_ seconds: Int) -> String {
        String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}
