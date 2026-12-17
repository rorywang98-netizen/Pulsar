import Foundation

// MARK: - v1.8.0 Codex Device-Code Login Regression

private final class DeviceLoginPromptBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: CodexDeviceCodePrompt?
    private var count = 0

    func set(_ prompt: CodexDeviceCodePrompt) {
        lock.lock()
        stored = prompt
        count += 1
        lock.unlock()
    }

    var value: CodexDeviceCodePrompt? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    var calls: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}

private func makeFakeCodexBinary(_ body: String) throws -> (dir: URL, binary: URL) {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("pulsar-device-auth-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let binary = dir.appendingPathComponent("codex", isDirectory: false)
    try ("#!/bin/sh\n" + body + "\n").write(to: binary, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
    return (dir, binary)
}

// Synthetic sample shaped like "codex login --device-auth" output (fake code, no secrets).
private let sampleDeviceAuthOutput =
    "\u{1B}[1mWelcome to Codex [v0.178.0]\u{1B}[0m\n" +
    "\u{1B}[90mOpenAI's command-line coding agent\u{1B}[0m\n\n" +
    "Follow these steps to sign in with ChatGPT using device code authorization:\n\n" +
    "1. Open this link in your browser and sign in to your account\n" +
    "   \u{1B}[94mhttps://auth.openai.com/codex/device\u{1B}[0m\n\n" +
    "2. Enter this one-time code \u{1B}[90m(expires in 15 minutes)\u{1B}[0m\n" +
    "   \u{1B}[94mABCD-12345\u{1B}[0m\n\n" +
    "\u{1B}[90mDevice codes are a common phishing target. Never share this code.\u{1B}[0m\n"

private let fakeScriptOutput = #"printf '\033[1mWelcome to Codex\033[0m\n\n1. Open this link in your browser and sign in to your account\n   \033[94mhttps://auth.openai.com/codex/device\033[0m\n\n2. Enter this one-time code \033[90m(expires in 15 minutes)\033[0m\n   \033[94mWXYZ-98765\033[0m\n'"#

func verifyCodexDeviceLoginRegression(_ check: (Bool, String) -> Void) async {
    // Arguments
    let deviceArgs = CodexProvider.isolatedLoginArguments(deviceAuth: true)
    check(deviceArgs == ["login", "--device-auth", "-c", "cli_auth_credentials_store=\"file\""], "device-auth args must add --device-auth and keep file credential store")
    let browserArgs = CodexProvider.isolatedLoginArguments(deviceAuth: false)
    check(browserArgs == ["login", "-c", "cli_auth_credentials_store=\"file\""], "browser fallback args must stay unchanged")
    check(CodexDeviceAuthParser.loginTimeoutSeconds == 930, "device-code login timeout must be 15m30s")
    check(CodexDeviceAuthParser.codeLifetimeSeconds == 900, "one-time code lifetime must be 15 minutes")

    // ANSI stripping & parsing
    let clean = CodexDeviceAuthParser.stripANSI(sampleDeviceAuthOutput)
    check(!clean.contains("\u{1B}"), "stripANSI must remove all ESC sequences")
    check(clean.contains("ABCD-12345"), "stripANSI must keep visible text")
    check(CodexDeviceAuthParser.stripANSI("\u{1B}]8;;https://x\u{07}link\u{1B}]8;;\u{07}") == "link", "stripANSI must remove OSC hyperlinks")
    check(CodexDeviceAuthParser.verificationURL(in: sampleDeviceAuthOutput)?.absoluteString == "https://auth.openai.com/codex/device", "must parse verification URL")
    check(CodexDeviceAuthParser.userCode(in: sampleDeviceAuthOutput) == "ABCD-12345", "must parse one-time code from the line after the hint")
    check(CodexDeviceAuthParser.userCode(in: "Enter this one-time code: qwer-7788\n") == "QWER-7788", "must parse code after colon on the hint line")
    check(CodexDeviceAuthParser.userCode(in: "Welcome to Codex\nPlease wait...\n") == nil, "no code-shaped line means no code")
    check(CodexDeviceAuthParser.prompt(from: "1. Open https://auth.openai.com/codex/device\n") == nil, "link without code must not produce a prompt")
    check(CodexDeviceAuthParser.verificationURL(in: "open https://evil.example.com/codex/device now") == nil, "non-OpenAI hosts must be ignored")
    check(CodexDeviceAuthParser.verificationURL(in: "see https://auth.openai.com/codex/device.")?.absoluteString == "https://auth.openai.com/codex/device", "trailing punctuation must be trimmed")
    let fallbackPrompt = CodexDeviceAuthParser.prompt(from: "Enter this one-time code\n  ZXCV-1234\n open https://evil.example.com/device\n")
    check(fallbackPrompt?.verificationURL.absoluteString == CodexDeviceAuthParser.defaultVerificationURLString, "untrusted links fall back to the official device URL")

    let issued = Date(timeIntervalSince1970: 1_800_000_000)
    if let prompt = CodexDeviceAuthParser.prompt(from: sampleDeviceAuthOutput, now: issued) {
        check(prompt.expiresAt == issued.addingTimeInterval(900), "prompt must expire 15 minutes after issue")
        check(prompt.remainingSeconds(at: issued.addingTimeInterval(60)) == 840, "countdown must report remaining seconds")
        check(prompt.remainingSeconds(at: issued.addingTimeInterval(2_000)) == 0, "countdown must clamp at zero")
    } else {
        check(false, "sample output must produce a prompt")
    }

    check(CodexDeviceAuthParser.indicatesDeviceAuthDisabled("Error: \u{1B}[31mdevice code login is not enabled\u{1B}[0m for this account"), "must detect disabled device code login")
    check(!CodexDeviceAuthParser.indicatesDeviceAuthDisabled(sampleDeviceAuthOutput), "normal output must not look disabled")

    // Errors & UI state
    check(CodexDeviceLoginError.deviceAuthDisabled.suggestsBrowserFallback, "disabled device auth must offer browser fallback")
    check(CodexDeviceLoginError.codeNotReceived(exitCode: 1).suggestsBrowserFallback, "missing code must offer browser fallback")
    check(!CodexDeviceLoginError.cancelled.suggestsBrowserFallback, "cancel must not offer browser fallback")
    check(CodexDeviceLoginError.deviceAuthDisabled.localizedDescription.contains("设置 → 安全"), "disabled message must point to ChatGPT security settings")
    check(CodexDeviceLoginPhase.waitingForCode.isInProgress && !CodexDeviceLoginPhase.succeeded.isInProgress, "phase progress flags")

    // QR code
    if let qr = CodexDeviceQRCode.cgImage(for: CodexDeviceAuthParser.defaultVerificationURLString) {
        check(qr.width >= 100 && qr.width == qr.height, "QR code must be a square image of usable size")
    } else {
        check(false, "CIQRCodeGenerator must produce an image")
    }

    let env = ["PATH": "/usr/bin:/bin"]

    // Runner: prompt delivered, then cancel terminates the child quickly
    do {
        let fake = try makeFakeCodexBinary(fakeScriptOutput + "\nexec sleep 30")
        defer { try? FileManager.default.removeItem(at: fake.dir) }
        let cancellation = CodexLoginCancellation()
        let box = DeviceLoginPromptBox()
        let started = Date()
        do {
            _ = try await CodexIsolatedLoginRunner.run(
                binaryURL: fake.binary,
                arguments: CodexProvider.isolatedLoginArguments(deviceAuth: true),
                environment: env,
                timeoutSeconds: 20,
                timeoutMessage: "timeout",
                captureDeviceCode: true,
                codeEmissionTimeoutSeconds: 10,
                cancellation: cancellation,
                onPrompt: { prompt in
                    box.set(prompt)
                    cancellation.cancel()
                }
            )
            check(false, "cancelled run must throw")
        } catch let error as CodexDeviceLoginError {
            check(error == .cancelled, "cancel must surface CodexDeviceLoginError.cancelled")
        }
        check(Date().timeIntervalSince(started) < 6, "cancel must terminate the child promptly")
        check(box.value?.userCode == "WXYZ-98765", "runner must parse code from piped ANSI output")
        check(box.value?.verificationURL.absoluteString == "https://auth.openai.com/codex/device", "runner must parse link")
        check(box.calls == 1, "prompt must be delivered exactly once")
    } catch {
        check(false, "runner cancel test threw \(error)")
    }

    // Runner: pre-cancelled never launches the process
    do {
        let fake = try makeFakeCodexBinary("touch \"$MARKER\"")
        defer { try? FileManager.default.removeItem(at: fake.dir) }
        let marker = fake.dir.appendingPathComponent("launched").path
        let cancellation = CodexLoginCancellation()
        cancellation.cancel()
        do {
            _ = try await CodexIsolatedLoginRunner.run(
                binaryURL: fake.binary, arguments: [], environment: env.merging(["MARKER": marker]) { $1 },
                timeoutSeconds: 5, timeoutMessage: "timeout", captureDeviceCode: true,
                cancellation: cancellation
            )
            check(false, "pre-cancelled run must throw")
        } catch let error as CodexDeviceLoginError {
            check(error == .cancelled, "pre-cancelled run must report cancelled")
        }
        check(!FileManager.default.fileExists(atPath: marker), "pre-cancelled run must not launch codex")
    } catch {
        check(false, "pre-cancel test threw \(error)")
    }

    // Runner: device code login disabled
    do {
        let fake = try makeFakeCodexBinary("printf 'Error: device code login is not enabled for this workspace\\n' >&2\nexit 1")
        defer { try? FileManager.default.removeItem(at: fake.dir) }
        do {
            _ = try await CodexIsolatedLoginRunner.run(
                binaryURL: fake.binary, arguments: [], environment: env,
                timeoutSeconds: 5, timeoutMessage: "timeout", captureDeviceCode: true, codeEmissionTimeoutSeconds: 5
            )
            check(false, "disabled run must throw")
        } catch let error as CodexDeviceLoginError {
            check(error == .deviceAuthDisabled, "disabled output must map to deviceAuthDisabled, got \(error)")
        }
    } catch {
        check(false, "disabled test threw \(error)")
    }

    // Runner: silent non-zero exit -> no code
    do {
        let fake = try makeFakeCodexBinary("exit 3")
        defer { try? FileManager.default.removeItem(at: fake.dir) }
        do {
            _ = try await CodexIsolatedLoginRunner.run(
                binaryURL: fake.binary, arguments: [], environment: env,
                timeoutSeconds: 5, timeoutMessage: "timeout", captureDeviceCode: true, codeEmissionTimeoutSeconds: 5
            )
            check(false, "silent failure must throw")
        } catch let error as CodexDeviceLoginError {
            check(error == .codeNotReceived(exitCode: 3), "silent failure must map to codeNotReceived(3), got \(error)")
        }
    } catch {
        check(false, "silent exit test threw \(error)")
    }

    // Runner: no code within the emission window
    do {
        let fake = try makeFakeCodexBinary("echo 'Welcome to Codex'\nexec sleep 20")
        defer { try? FileManager.default.removeItem(at: fake.dir) }
        let started = Date()
        do {
            _ = try await CodexIsolatedLoginRunner.run(
                binaryURL: fake.binary, arguments: [], environment: env,
                timeoutSeconds: 10, timeoutMessage: "timeout", captureDeviceCode: true, codeEmissionTimeoutSeconds: 0.6
            )
            check(false, "code emission timeout must throw")
        } catch let error as CodexDeviceLoginError {
            check(error == .codeNotReceived(exitCode: nil), "emission timeout must map to codeNotReceived(nil), got \(error)")
        }
        check(Date().timeIntervalSince(started) < 6, "emission timeout must stop the child promptly")
    } catch {
        check(false, "emission timeout test threw \(error)")
    }

    // Runner: successful exit after printing the prompt
    do {
        let fake = try makeFakeCodexBinary(fakeScriptOutput + "\nexit 0")
        defer { try? FileManager.default.removeItem(at: fake.dir) }
        let box = DeviceLoginPromptBox()
        let outcome = try await CodexIsolatedLoginRunner.run(
            binaryURL: fake.binary, arguments: [], environment: env,
            timeoutSeconds: 5, timeoutMessage: "timeout", captureDeviceCode: true, codeEmissionTimeoutSeconds: 5,
            onPrompt: { box.set($0) }
        )
        check(outcome.exitCode == 0 && outcome.promptDelivered, "successful run must report exit 0 with prompt delivered")
        check(box.value?.userCode == "WXYZ-98765", "quick-exit output must still be drained and parsed")
    } catch {
        check(false, "success test threw \(error)")
    }

    // Runner: overall timeout keeps the generic message
    do {
        let fake = try makeFakeCodexBinary("exec sleep 20")
        defer { try? FileManager.default.removeItem(at: fake.dir) }
        do {
            _ = try await CodexIsolatedLoginRunner.run(
                binaryURL: fake.binary, arguments: [], environment: env,
                timeoutSeconds: 0.5, timeoutMessage: "Codex 登录超时（5 分钟）", captureDeviceCode: false
            )
            check(false, "timeout must throw")
        } catch let error as ProviderAdapterError {
            check(error.localizedDescription.contains("超时"), "timeout must keep the existing timeout message")
        }
    } catch {
        check(false, "timeout test threw \(error)")
    }
}
