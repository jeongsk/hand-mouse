#if os(macOS)
import AppKit
import Combine
import Foundation
import SwiftUI

/// 손 조작 중인지를 자동 업데이트 스크립트(scripts/auto-update.sh)에 알리는 파일.
/// 손 조작을 켜고 끌 때마다 "active <pid>" 또는 "idle <pid>"를 쓴다.
/// 스크립트는 active 이거나, idle 로 바뀐 지 몇 분이 안 됐으면 앱을 바꾸지 않고 기다린다.
enum ActivityMarker {
    static var url: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base
            .appendingPathComponent("HandMouse", isDirectory: true)
            .appendingPathComponent("activity")
    }

    static func write(active: Bool) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let text = "\(active ? "active" : "idle") \(pid)\n"
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }
}

/// auto-update.sh 가 돌려주는 결과 한 줄 ("<종류>\t<설명>").
struct UpdateResult: Equatable {
    enum Kind: String {
        case uptodate, available, updating, updated, busy, skipped, failed
    }

    let kind: Kind
    let text: String

    var title: String {
        switch kind {
        case .uptodate: return "최신 버전이에요"
        case .available, .updating: return "업데이트 중이에요"
        case .updated: return "업데이트했어요"
        case .busy: return "잠시 뒤에 다시 해 주세요"
        case .skipped: return "업데이트하지 않았어요"
        case .failed: return "업데이트하지 못했어요"
        }
    }

    /// 마지막 줄부터 거슬러 올라가 처음 읽히는 결과 줄을 쓴다.
    static func parse(_ output: String) -> UpdateResult? {
        for line in output.split(separator: "\n").reversed() {
            let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
            guard parts.count == 2, let kind = Kind(rawValue: parts[0]) else { continue }
            return UpdateResult(kind: kind, text: parts[1])
        }
        return nil
    }
}

/// 메뉴의 '업데이트 확인'과 설정 창의 자동 업데이트 켜고 끄기.
/// 실제 일은 저장소의 scripts/auto-update.sh 가 한다. 상태는 메인 스레드에서만 바꾼다.
final class UpdateController: ObservableObject, @unchecked Sendable {
    static let repoPathKey = "HandMouseRepoPath"
    static let agentLabel = "com.jeongsk.handmouse.autoupdate"
    static var logPath: String {
        (NSHomeDirectory() as NSString).appendingPathComponent("Library/Logs/HandMouse/update.log")
    }

    private static var agentPlistPath: String {
        (NSHomeDirectory() as NSString).appendingPathComponent("Library/LaunchAgents/\(agentLabel).plist")
    }

    private static var resultFilePath: String {
        (NSHomeDirectory() as NSString).appendingPathComponent("Library/Caches/HandMouse/last-update.txt")
    }

    /// 앱을 만든 저장소 폴더. build-app.sh 가 Info.plist 에 적어 둔다.
    static var bundleRepoPath: String? {
        Bundle.main.object(forInfoDictionaryKey: repoPathKey) as? String
    }

    private let defaults: UserDefaults

    /// 저장소 폴더. 설정 창에서 바꾸면 기억하고, 비우면 앱을 만든 폴더로 돌아간다.
    @Published var repoPath: String {
        didSet {
            guard repoPath != oldValue else { return }
            let trimmed = repoPath.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed == Self.bundleRepoPath {
                defaults.removeObject(forKey: Self.repoPathKey)
            } else {
                defaults.set(trimmed, forKey: Self.repoPathKey)
            }
        }
    }

    @Published private(set) var isWorking = false
    @Published private(set) var autoUpdateEnabled: Bool
    /// 설정 창에 보이는 마지막 결과.
    @Published private(set) var lastMessage: String?

    /// 메뉴 막대에 결과를 보일 때 부른다 (메인 스레드).
    var onResult: ((UpdateResult) -> Void)?
    /// 확인·업데이트를 시작하거나 끝낼 때 부른다 (메인 스레드).
    var onWorkingChange: ((Bool) -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        repoPath = defaults.string(forKey: Self.repoPathKey) ?? Self.bundleRepoPath ?? ""
        autoUpdateEnabled = FileManager.default.fileExists(atPath: Self.agentPlistPath)
    }

    var repoDirectory: String {
        (repoPath.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
    }

    var scriptPath: String {
        (repoDirectory as NSString).appendingPathComponent("scripts/auto-update.sh")
    }

    var scriptExists: Bool {
        !repoDirectory.isEmpty && FileManager.default.fileExists(atPath: scriptPath)
    }

    func refreshAutoUpdateState() {
        autoUpdateEnabled = FileManager.default.fileExists(atPath: Self.agentPlistPath)
    }

    // MARK: - 지금 확인하고 업데이트

    /// 새 커밋이 있는지 보고, 있으면 바로 업데이트한다.
    /// 업데이트가 되면 update.sh 가 이 앱을 끄고 새 앱을 켠다.
    func checkAndUpdate() {
        guard !isWorking else { return }
        guard scriptExists else {
            report(UpdateResult(
                kind: .failed,
                text: "저장소 폴더에서 scripts/auto-update.sh 를 찾지 못했어요. 설정 > 업데이트에서 git으로 받은 hand-mouse 폴더를 골라 주세요."
            ))
            return
        }
        setWorking(true)
        run(["check"], captureOutput: true) { [weak self] status, output in
            guard let self = self else { return }
            let checked = UpdateResult.parse(output)
                ?? UpdateResult(kind: .failed, text: "확인하지 못했어요 (종료 코드 \(status)). 기록: \(Self.logPath)")
            guard checked.kind == .available else {
                self.setWorking(false)
                self.report(checked)
                return
            }
            self.report(UpdateResult(
                kind: .updating,
                text: "\(checked.text) 빌드가 끝나면 앱이 잠깐 꺼졌다가 다시 켜져요. 처음에는 몇 분 걸릴 수 있어요."
            ))
            // 출력은 스크립트가 기록 파일에 남긴다. 이 앱이 꺼져도 스크립트는 계속 돈다.
            self.run(["now"], captureOutput: false) { [weak self] status, _ in
                guard let self = self else { return }
                // 성공하면 보통 여기까지 오기 전에 이 앱이 꺼진다.
                let final = self.readResultFile()
                    ?? UpdateResult(kind: status == 0 ? .updated : .failed,
                                    text: status == 0 ? "업데이트했어요." : "업데이트하지 못했어요. 기록: \(Self.logPath)")
                self.setWorking(false)
                self.report(final)
            }
        }
    }

    // MARK: - 자동 업데이트 켜고 끄기

    func setAutoUpdate(_ on: Bool) {
        guard !isWorking else { return }
        guard scriptExists else {
            if on {
                lastMessage = "저장소 폴더에서 scripts/auto-update.sh 를 찾지 못해 켜지 못했어요."
            } else {
                removeAgentDirectly()
            }
            refreshAutoUpdateState()
            return
        }
        setWorking(true)
        run([on ? "on" : "off"], captureOutput: true, includeErrors: true) { [weak self] status, output in
            guard let self = self else { return }
            self.setWorking(false)
            self.refreshAutoUpdateState()
            let lines = output.split(separator: "\n").map(String.init)
            if status == 0 {
                self.lastMessage = lines.first ?? (on ? "자동 업데이트를 켰어요." : "자동 업데이트를 껐어요.")
            } else {
                let reason = lines.last ?? "종료 코드 \(status)"
                self.lastMessage = "자동 업데이트를 \(on ? "켜지" : "끄지") 못했어요: \(reason)"
            }
        }
    }

    /// 저장소 폴더를 옮겨 스크립트가 없어도 끌 수는 있게 한다.
    private func removeAgentDirectly() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["bootout", "gui/\(getuid())/\(Self.agentLabel)"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
        try? FileManager.default.removeItem(atPath: Self.agentPlistPath)
        lastMessage = "자동 업데이트를 껐어요."
    }

    // MARK: - 저장소 폴더 고르기

    func chooseRepoFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "선택"
        panel.message = "git으로 받은 hand-mouse 저장소 폴더를 골라 주세요."
        if !repoDirectory.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: repoDirectory)
        }
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            repoPath = url.path
        }
    }

    // MARK: - 내부

    private func setWorking(_ value: Bool) {
        isWorking = value
        onWorkingChange?(value)
    }

    private func report(_ result: UpdateResult) {
        lastMessage = "\(result.title): \(result.text)"
        onResult?(result)
    }

    private func readResultFile() -> UpdateResult? {
        guard let text = try? String(contentsOfFile: Self.resultFilePath, encoding: .utf8) else { return nil }
        return UpdateResult.parse(text)
    }

    /// 스크립트를 돌리고 끝나면 메인 스레드에서 completion 을 부른다.
    private func run(
        _ arguments: [String],
        captureOutput: Bool,
        includeErrors: Bool = false,
        completion: @escaping (Int32, String) -> Void
    ) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [scriptPath] + arguments
        process.currentDirectoryURL = URL(fileURLWithPath: repoDirectory)
        process.standardInput = FileHandle.nullDevice

        let pipe = Pipe()
        if captureOutput {
            process.standardOutput = pipe
            process.standardError = includeErrors ? pipe : FileHandle.nullDevice
        } else {
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
        }

        // 출력은 짧지만, 파이프가 차서 멈추지 않게 따로 읽는다.
        let reader = OutputReader()
        if captureOutput {
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                } else {
                    reader.append(data)
                }
            }
        }

        process.terminationHandler = { finished in
            let status = finished.terminationStatus
            if captureOutput {
                pipe.fileHandleForReading.readabilityHandler = nil
                reader.append(pipe.fileHandleForReading.readDataToEndOfFile())
            }
            let output = reader.text
            DispatchQueue.main.async {
                completion(status, output)
            }
        }

        do {
            try process.run()
        } catch {
            completion(-1, "failed\t스크립트를 실행하지 못했어요: \(error.localizedDescription)")
        }
    }
}

/// 여러 스레드에서 들어오는 출력을 모은다.
private final class OutputReader: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        lock.lock()
        data.append(chunk)
        lock.unlock()
    }

    var text: String {
        lock.lock()
        defer { lock.unlock() }
        return String(decoding: data, as: UTF8.self)
    }
}

/// 메뉴 막대 아이콘 아래에 잠깐 뜨는 결과 창.
struct UpdateResultView: View {
    let result: UpdateResult

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if result.kind == .updating || result.kind == .available {
                    ProgressView().controlSize(.small)
                }
                Text(result.title).font(.headline)
            }
            Text(result.text)
                .fixedSize(horizontal: false, vertical: true)
            if result.kind == .failed {
                Text("기록: \(UpdateController.logPath)")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .textSelection(.enabled)
            }
        }
        .padding(14)
        .frame(width: 320, alignment: .leading)
    }
}
#endif
