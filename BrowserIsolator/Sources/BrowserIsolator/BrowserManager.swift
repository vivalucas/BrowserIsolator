import Foundation
import AppKit
import ApplicationServices
import Darwin
import IsolatorCore

// MARK: - 下载状态

enum DownloadState: Equatable {
    case idle
    case fetchingInfo
    case downloading(progress: Double)
    case extracting
    case verifying
    case failed(String)
}

// MARK: - 浏览器错误

enum BrowserError: LocalizedError {
    case noAvailablePort(preferred: Int, range: Int)
    case chromiumNotReady(String)
    case downloadFailed(String)

    var errorDescription: String? {
        switch self {
        case .noAvailablePort(let preferred, let range):
            return "无法找到可用端口（尝试范围：\(preferred)-\(preferred + range - 1)）"
        case .chromiumNotReady(let reason):
            return "浏览器不可用：\(reason)"
        case .downloadFailed(let reason):
            return "下载浏览器失败：\(reason)"
        }
    }
}

func preferredDebugPort(for profile: Profile) -> Int? {
    // Keep malformed / very large IDs outside the valid port range without overflowing.
    let number = min(max(profile.instanceNumber, 1), 65536)
    if profile.collectorDebugEnabled { return 41000 + number }
    if profile.fingerprintEnabled { return 40000 + number }
    return nil
}

func browserLaunchArguments(
    profileDir: String,
    debugPort: Int? = nil,
    additionalArguments: [String] = []
) -> [String] {
    var arguments = [
        "--user-data-dir=\(profileDir)",
        "--no-first-run"
    ]
    if let debugPort {
        arguments.append("--remote-debugging-address=127.0.0.1")
        arguments.append("--remote-debugging-port=\(debugPort)")
    }
    arguments.append(contentsOf: additionalArguments)
    return arguments
}

// MARK: - BrowserManager

@MainActor
class BrowserManager: ObservableObject {
    static var shared: BrowserManager?

    @Published var config: AppConfig
    @Published var runningProfiles: Set<String> = []
    @Published var startingProfiles: Set<String> = []
    @Published var stoppingProfiles: Set<String> = []
    @Published var chromiumReady: Bool = false
    @Published var downloadState: DownloadState = .idle

    private let configStore = ConfigStore()
    private var processes: [String: Process] = [:]
    private var automationGenerations: [String: String] = [:]
    private var automationBroker: AutomationBroker?
    private var automationServer: AutomationServer?
    private var automationListenerError: String?
    private var fingerprintInjectors: [String: FingerprintInjector] = [:]
    private var debugPorts: [String: Int] = [:]
    private var pendingExternalURLs: [String: [URL]] = [:]

    // Chrome 官方下载地址（Universal 版本，支持 Intel 和 Apple Silicon）
    private let chromeDownloadURL = "https://dl.google.com/chrome/mac/universal/stable/GGRO/googlechrome.dmg"

    let currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    private let releasesURL = "https://github.com/vivalucas/BrowserIsolator/releases"
    private let issuesURL = "https://github.com/vivalucas/BrowserIsolator/issues"
    let contactEmail = "lucas6.zju@vip.163.com"
    private let latestReleaseAPI = "https://api.github.com/repos/vivalucas/BrowserIsolator/releases/latest"
    private static let defaultOpenProfileFolderKey = "DefaultOpenProfileFolder"

    @Published var profileSizes: [String: Int64] = [:]
    @Published var profileLastUsed: [String: Date] = [:]
    @Published var profileErrors: [String: String] = [:]
    @Published var configLoadAlert: ConfigLoadAlert?
    @Published var configSaveAlert: ConfigSaveAlert?
    private var profileScanGeneration: UInt64 = 0


    @Published var updateAlert: UpdateAlert?
    @Published var showQuitConfirm: Bool = false
    @Published var externalLinkAlert: ExternalLinkAlert?

    enum UpdateAlert: Identifiable {
        case upToDate
        case updateAvailable(latest: String)
        case checkFailed

        var id: String {
            switch self {
            case .upToDate: return "upToDate"
            case .updateAvailable(let v): return "update-\(v)"
            case .checkFailed: return "checkFailed"
            }
        }
    }

    struct ExternalLinkAlert: Identifiable {
        enum Kind {
            case link(URL)
            case noAvailableProfile(URL?)
        }

        let id = UUID()
        let kind: Kind
    }

    struct ConfigSaveAlert: Identifiable {
        let id = UUID()
        let message: String
    }



    var chromiumExePath: String {
        AppPaths.chromiumDir
            .appendingPathComponent("Google Chrome.app")
            .appendingPathComponent("Contents/MacOS/Google Chrome")
            .path
    }

    func debugPort(for profile: Profile) -> Int? {
        debugPorts[profile.folder]
    }

    var chromeVersionText: String? {
        let infoPlist = AppPaths.chromiumDir
            .appendingPathComponent("Google Chrome.app")
            .appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: infoPlist),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return nil
        }
        return plist["CFBundleShortVersionString"] as? String
    }

    var existingChromiumAvailable: Bool {
        isChromiumExecutableReady()
    }

    init() {
        AppPaths.ensureDirectories()
        let loadResult = configStore.load()
        self.config = loadResult.config
        self.configLoadAlert = loadResult.alert
        if let saveError = loadResult.saveError, loadResult.alert == nil {
            self.configSaveAlert = ConfigSaveAlert(message: saveError)
        }
        self.profileLastUsed = loadResult.config.profiles.reduce(into: [:]) { result, profile in
            if let lastUsed = profile.lastUsed { result[profile.folder] = lastUsed }
        }
        BrowserManager.shared = self
        ensureProfileDirs()

        chromiumReady = isChromiumExecutableReady()
        if !chromiumReady {
            downloadChromium()
        }

        scanProfileInfo()
        startAutomationService()
    }

    // MARK: - 启动 / 关闭

    func startProfile(_ profile: Profile, urls: [URL] = []) {
        guard chromiumReady,
              !stoppingProfiles.contains(profile.folder) else { return }

        if startingProfiles.contains(profile.folder) {
            if !urls.isEmpty {
                pendingExternalURLs[profile.folder, default: []].append(contentsOf: urls)
            }
            return
        }

        if let browser = processes[profile.folder], runningProfiles.contains(profile.folder) {
            if !urls.isEmpty {
                do {
                    let process = launchProfileProcess(profile, additionalArguments: urls.map(\.absoluteString))
                    let openedAt = Date()
                    process.terminationHandler = { [weak self, folder = profile.folder] launcher in
                        let delivered = launcher.terminationReason == .exit && launcher.terminationStatus == 0
                        Task { @MainActor in
                            guard let self, self.processes[folder] === browser else { return }
                            if delivered {
                                self.recordLastOpened(folder, date: openedAt)
                            } else if let url = urls.first {
                                self.externalLinkAlert = ExternalLinkAlert(kind: .link(url))
                            }
                        }
                    }
                    try process.run()
                } catch {
                    profileErrors[profile.folder] = error.localizedDescription
                    if let url = urls.first { externalLinkAlert = ExternalLinkAlert(kind: .link(url)) }
                    print("[BrowserIsolator] 向已运行环境 \(profile.folder) 打开链接失败: \(error)")
                }
            }
            return
        }

        startingProfiles.insert(profile.folder)

        do {
            profileErrors.removeValue(forKey: profile.folder)
            try validateChromiumExecutable()
            let debugPort = try debugPortIfNeeded(for: profile)

            let process = launchProfileProcess(
                profile,
                debugPort: debugPort,
                additionalArguments: urls.map(\.absoluteString)
            )
            process.terminationHandler = { [weak self, folder = profile.folder] terminated in
                Task { @MainActor in
                    self?.handleProcessTerminated(folder, process: terminated, initialURL: urls.first)
                }
            }
            try process.run()
            processes[profile.folder] = process
            automationGenerations[profile.folder] = UUID().uuidString
            if let debugPort {
                debugPorts[profile.folder] = debugPort
            }
            runningProfiles.insert(profile.folder)
            let openedAt = Date()
            recordLastUsed(profile.folder, date: openedAt)

            if let debugPort, profile.fingerprintEnabled {
                // 启动 browser-level CDP 监听；新 tab 由 Target 事件驱动注入。
                let injector = FingerprintInjector(debugPort: debugPort, instanceNumber: profile.instanceNumber)
                fingerprintInjectors[profile.folder] = injector
                Task { await injector.startInjection() }
            }

            // 启动成功，延迟移除 starting 状态，让用户能看到反馈
            Task { [weak self, profile] in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let self, self.processes[profile.folder] === process, process.isRunning,
                      self.startingProfiles.remove(profile.folder) != nil else { return }
                self.recordLastOpened(profile.folder, date: openedAt)
                if let queuedURLs = self.pendingExternalURLs.removeValue(forKey: profile.folder),
                   !queuedURLs.isEmpty {
                    self.startProfile(profile, urls: queuedURLs)
                }
            }
        } catch {
            startingProfiles.remove(profile.folder)
            debugPorts.removeValue(forKey: profile.folder)
            pendingExternalURLs.removeValue(forKey: profile.folder)
            profileErrors[profile.folder] = error.localizedDescription
            if let url = urls.first { externalLinkAlert = ExternalLinkAlert(kind: .link(url)) }
            print("[BrowserIsolator] 启动环境 \(profile.folder) 失败: \(error)")
        }
    }

    private func launchProfileProcess(
        _ profile: Profile,
        debugPort: Int? = nil,
        additionalArguments: [String] = []
    ) -> Process {
        let profileDir = AppPaths.profilesDir.appendingPathComponent(profile.folder).path
        let process = Process()
        process.executableURL = URL(fileURLWithPath: chromiumExePath)
        process.arguments = browserLaunchArguments(
            profileDir: profileDir,
            debugPort: debugPort,
            additionalArguments: additionalArguments
        )
        return process
    }

    private func debugPortIfNeeded(for profile: Profile) throws -> Int? {
        guard let preferred = preferredDebugPort(for: profile) else { return nil }
        return try findAvailablePort(preferred: preferred)
    }

    /// 从首选端口开始查找可用端口，最多尝试 10 个
    private func findAvailablePort(preferred: Int) throws -> Int {
        for offset in 0..<10 {
            let port = preferred + offset
            if isPortAvailable(port) { return port }
        }
        throw BrowserError.noAvailablePort(preferred: preferred, range: 10)
    }

    private func isPortAvailable(_ port: Int) -> Bool {
        guard (1...65535).contains(port), !debugPorts.values.contains(port) else { return false }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(port).bigEndian
        addr.sin_addr.s_addr = UInt32(0x7F000001).bigEndian // 127.0.0.1

        let sock = socket(AF_INET, SOCK_STREAM, 0)
        guard sock >= 0 else { return false }
        defer { close(sock) }

        let result = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { addrPtr in
                Darwin.bind(sock, addrPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0
    }

    func stopProfile(_ profile: Profile) {
        guard !stoppingProfiles.contains(profile.folder) else { return }
        startingProfiles.remove(profile.folder)
        pendingExternalURLs.removeValue(forKey: profile.folder)
        if let injector = fingerprintInjectors.removeValue(forKey: profile.folder) {
            Task { await injector.disconnect() }
        }
        debugPorts.removeValue(forKey: profile.folder)
        guard let process = processes[profile.folder] else { return }
        stoppingProfiles.insert(profile.folder)
        if !process.isRunning {
            finishStoppedProfile(profile.folder)
            return
        }
        let pid = process.processIdentifier
        process.terminationHandler = nil
        kill(pid, SIGTERM)
        Task { [weak self, folder = profile.folder] in
            await Self.waitForProcessExit(process, pid: pid, timeout: 5)
            guard self?.processes[folder] === process else { return }
            self?.finishStoppedProfile(folder)
        }
    }

    func stopAll() {
        startingProfiles.removeAll()
        pendingExternalURLs.removeAll()
        for (_, injector) in fingerprintInjectors { Task { await injector.disconnect() } }
        fingerprintInjectors.removeAll()
        debugPorts.removeAll()
        let stoppedFolders = Array(runningProfiles)
        let processesToStop = processes
        stoppingProfiles.formUnion(stoppedFolders)
        let runningProcesses = processesToStop.compactMap { _, process -> (Process, pid_t)? in
            process.terminationHandler = nil
            guard process.isRunning else { return nil }
            return (process, process.processIdentifier)
        }
        for (_, pid) in runningProcesses {
            kill(pid, SIGTERM)
        }
        Task { [weak self] in
            await withTaskGroup(of: Void.self) { group in
                for (process, pid) in runningProcesses {
                    group.addTask {
                        await Self.waitForProcessExit(process, pid: pid, timeout: 5)
                    }
                }
            }
            let currentFolders = stoppedFolders.filter { self?.processes[$0] === processesToStop[$0] }
            self?.finishStoppedProfiles(currentFolders)
        }
    }

    func stopAllThenQuit() {
        stopAll()
        Task {
            for _ in 0..<60 {
                if runningProfiles.isEmpty && stoppingProfiles.isEmpty {
                    NSApp.terminate(nil)
                    return
                }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            NSApp.terminate(nil)
        }
    }

    /// 发送 SIGTERM 并等待所有进程真正退出（用于 app 退出时调用）
    func stopAllAndWait() {
        pendingExternalURLs.removeAll()
        for (_, injector) in fingerprintInjectors { Task { await injector.disconnect() } }
        fingerprintInjectors.removeAll()
        debugPorts.removeAll()
        var running: [(Process, pid_t)] = []
        for (_, process) in processes {
            process.terminationHandler = nil
            if process.isRunning {
                running.append((process, process.processIdentifier))
            }
        }
        for (_, pid) in running {
            kill(pid, SIGTERM)
        }
        for _ in 0..<50 { // 50 * 0.1s = 5s
            var allDead = true
            for (_, pid) in running {
                if kill(pid, 0) == 0 { // 检查进程是否存在
                    allDead = false
                    break
                }
            }
            if allDead { break }
            Thread.sleep(forTimeInterval: 0.1)
        }
        for (_, pid) in running {
            if kill(pid, 0) == 0 {
                kill(pid, SIGKILL)
            }
        }
        processes.removeAll()
        runningProfiles.removeAll()
        stoppingProfiles.removeAll()
    }

    // MARK: - 状态检测

    @discardableResult
    private func finishStoppedProfile(_ folder: String) -> Bool {
        let hadProcess = processes.removeValue(forKey: folder) != nil
        let wasRunning = runningProfiles.contains(folder)
        let wasStopping = stoppingProfiles.contains(folder)
        guard hadProcess || wasRunning || wasStopping else { return false }

        runningProfiles.remove(folder)
        stoppingProfiles.remove(folder)
        recordLastUsed(folder)

        scanProfileInfo()
        return true
    }

    private func finishStoppedProfiles(_ folders: [String]) {
        let now = Date()
        var changed = false
        for folder in folders {
            let hadProcess = processes.removeValue(forKey: folder) != nil
            let wasRunning = runningProfiles.contains(folder)
            let wasStopping = stoppingProfiles.contains(folder)
            guard hadProcess || wasRunning || wasStopping else { continue }
            runningProfiles.remove(folder)
            stoppingProfiles.remove(folder)
            recordLastUsed(folder, date: now, saveImmediately: false)

            changed = true
        }
        if changed {
            saveConfig()
            scanProfileInfo()
        }
    }

    private func handleProcessTerminated(_ folder: String, process: Process, initialURL: URL?) {
        guard processes[folder] === process else { return }
        let exitedDuringStartup = startingProfiles.remove(folder) != nil
        if exitedDuringStartup {
            profileErrors[folder] = Localization().t("error.chrome_exited_startup")
        }
        let queuedURL = pendingExternalURLs.removeValue(forKey: folder)?.first
        if let url = (exitedDuringStartup ? initialURL : nil) ?? queuedURL {
            externalLinkAlert = ExternalLinkAlert(kind: .link(url))
        }
        if let injector = fingerprintInjectors.removeValue(forKey: folder) {
            Task { await injector.disconnect() }
        }
        debugPorts.removeValue(forKey: folder)
        finishStoppedProfile(folder)
    }

    // MARK: - Profile 管理

    @discardableResult
    func addProfile() -> Profile {
        let folder = "p\(nextAvailableProfileNumber())"
        let profile = Profile.newEnvironment(folder: folder)
        config.profiles.append(profile)
        let dir = AppPaths.profilesDir.appendingPathComponent(folder)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        saveConfig()
        scanProfileInfo()
        return profile
    }

    func deleteProfile(_ profile: Profile) {
        moveProfileToTrash(profile)
    }

    func moveProfileToTrash(_ profile: Profile) {
        guard !runningProfiles.contains(profile.folder),
              !startingProfiles.contains(profile.folder),
              !stoppingProfiles.contains(profile.folder) else { return }
        pendingExternalURLs.removeValue(forKey: profile.folder)
        let dir = AppPaths.profilesDir.appendingPathComponent(profile.folder)
        do {
            config = try configStore.removingProfile(folder: profile.folder, from: config) {
                if FileManager.default.fileExists(atPath: dir.path) {
                    var trashedURL: NSURL?
                    try FileManager.default.trashItem(at: dir, resultingItemURL: &trashedURL)
                }
            }
            configSaveAlert = nil
        } catch {
            profileErrors[profile.folder] = error.localizedDescription
            print("[BrowserIsolator] 删除环境 \(profile.folder) 失败: \(error)")
            return
        }
        if UserDefaults.standard.string(forKey: Self.defaultOpenProfileFolderKey) == profile.folder {
            UserDefaults.standard.removeObject(forKey: Self.defaultOpenProfileFolderKey)
        }
        profileSizes.removeValue(forKey: profile.folder)
        profileLastUsed.removeValue(forKey: profile.folder)

        profileErrors.removeValue(forKey: profile.folder)
        scanProfileInfo()
    }

    func updateDisplayName(for profile: Profile, newName: String) {
        guard let idx = config.profiles.firstIndex(where: { $0.folder == profile.folder }) else { return }
        config.profiles[idx].displayName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        saveConfig()
    }

    func updateNote(for profile: Profile, newNote: String) {
        guard let idx = config.profiles.firstIndex(where: { $0.folder == profile.folder }) else { return }
        config.profiles[idx].note = newNote.trimmingCharacters(in: .whitespacesAndNewlines)
        saveConfig()
    }

    func updateFingerprintEnabled(for profile: Profile, isEnabled: Bool) {
        guard canChangeFingerprintMode(for: profile),
              let idx = config.profiles.firstIndex(where: { $0.folder == profile.folder }) else { return }
        config.profiles[idx].fingerprintEnabled = isEnabled
        saveConfig()
    }

    func updateCollectorDebugEnabled(for profile: Profile, isEnabled: Bool) {
        guard canChangeFingerprintMode(for: profile),
              let idx = config.profiles.firstIndex(where: { $0.folder == profile.folder }) else { return }
        config.profiles[idx].collectorDebugEnabled = isEnabled
        saveConfig()
    }

    func updateCollectorDebugEnabled(for profiles: [Profile], isEnabled: Bool) {
        let editableFolders = Set(profiles.filter { canChangeFingerprintMode(for: $0) }.map(\.folder))
        guard !editableFolders.isEmpty else { return }
        var changed = false
        for idx in config.profiles.indices where editableFolders.contains(config.profiles[idx].folder) {
            guard config.profiles[idx].collectorDebugEnabled != isEnabled else { continue }
            config.profiles[idx].collectorDebugEnabled = isEnabled
            changed = true
        }
        if changed { saveConfig() }
    }

    func canChangeFingerprintMode(for profile: Profile) -> Bool {
        !runningProfiles.contains(profile.folder)
            && !startingProfiles.contains(profile.folder)
            && !stoppingProfiles.contains(profile.folder)
    }

    func defaultOpenProfile() -> Profile? {
        let storedFolder = UserDefaults.standard.string(forKey: Self.defaultOpenProfileFolderKey) ?? ""
        if let profile = config.profiles.first(where: { $0.folder == storedFolder }) {
            return profile
        }
        return config.profiles.min { $0.instanceNumber < $1.instanceNumber }
    }

    func clearProfileError(_ profile: Profile) {
        profileErrors.removeValue(forKey: profile.folder)
    }

    private func nextAvailableProfileNumber() -> Int {
        let usedNumbers = Set(config.profiles.compactMap {
            let number = Int($0.folder.dropFirst())
            return number.flatMap { $0 > 0 ? $0 : nil }
        })
        var candidate = 1
        while usedNumbers.contains(candidate) {
            candidate += 1
        }
        return candidate
    }

    private func saveConfig() {
        do {
            try configStore.save(config)
            configSaveAlert = nil
        } catch {
            let message = error.localizedDescription
            configSaveAlert = ConfigSaveAlert(message: message)
            print("[BrowserIsolator] 配置文件保存失败: \(error)")
        }
    }

    private func recordLastUsed(_ folder: String, date: Date = Date(), saveImmediately: Bool = true) {
        profileLastUsed[folder] = date
        if let idx = config.profiles.firstIndex(where: { $0.folder == folder }) {
            config.profiles[idx].lastUsed = date
            if saveImmediately { saveConfig() }
        }
    }

    private func recordLastOpened(_ folder: String, date: Date) {
        guard let idx = config.profiles.firstIndex(where: { $0.folder == folder }),
              config.profiles[idx].lastOpened.map({ $0 < date }) ?? true else { return }
        config.profiles[idx].lastOpened = date
        saveConfig()
    }

    // MARK: - 检查更新

    func checkForUpdates() {
        Task {
            do {
                guard let url = URL(string: latestReleaseAPI) else { throw URLError(.badURL) }
                var request = URLRequest(url: url)
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let httpResponse = response as? HTTPURLResponse else {
                    throw URLError(.badServerResponse)
                }
                guard httpResponse.statusCode == 200 else {
                    throw URLError(.init(rawValue: httpResponse.statusCode))
                }
                let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                guard let latestTag = json?["tag_name"] as? String else {
                    throw URLError(.cannotParseResponse)
                }
                let latest = latestTag.hasPrefix("v") ? String(latestTag.dropFirst()) : latestTag
                if latest.compare(currentVersion, options: .numeric) == .orderedDescending {
                    updateAlert = .updateAvailable(latest: latestTag)
                } else {
                    updateAlert = .upToDate
                }
            } catch {
                updateAlert = .checkFailed
                print("[BrowserIsolator] 检查更新失败: \(error)")
            }
        }
    }

    func openReleasesPage() {
        if let url = URL(string: releasesURL) {
            NSWorkspace.shared.open(url)
        }
    }

    func openIssuesPage() {
        if let url = URL(string: issuesURL) {
            NSWorkspace.shared.open(url)
        }
    }

    func openExternalURLs(_ urls: [URL]) {
        let validURLs = urls.filter { ["http", "https"].contains($0.scheme?.lowercased() ?? "") }
        guard !validURLs.isEmpty else { return }
        guard chromiumReady else {
            externalLinkAlert = ExternalLinkAlert(kind: .link(validURLs[0]))
            return
        }
        guard let profile = defaultOpenProfile() else {
            print("[BrowserIsolator] 外部链接到达，但没有可用环境")
            externalLinkAlert = ExternalLinkAlert(kind: .noAvailableProfile(validURLs[0]))
            return
        }
        if stoppingProfiles.contains(profile.folder) {
            externalLinkAlert = ExternalLinkAlert(kind: .link(validURLs[0]))
            return
        }
        if startingProfiles.contains(profile.folder) {
            pendingExternalURLs[profile.folder, default: []].append(contentsOf: validURLs)
            return
        }
        startProfile(profile, urls: validURLs)
    }

    func setAsDefaultBrowser() {
        guard let bundleID = Bundle.main.bundleIdentifier else { return }
        for scheme in ["http", "https"] {
            let status = LSSetDefaultHandlerForURLScheme(scheme as CFString, bundleID as CFString)
            if status != noErr {
                print("[BrowserIsolator] 设置默认浏览器失败: scheme=\(scheme), status=\(status)")
            }
        }
    }

    func copyContactEmail() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(contactEmail, forType: .string)
    }

    func copyExternalLink(_ url: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
    }

    // MARK: - 下载浏览器

    func downloadChromium() {
        // 防止并发下载
        if case .downloading = downloadState { return }
        if case .extracting = downloadState { return }
        if case .verifying = downloadState { return }
        if case .fetchingInfo = downloadState { return }

        downloadState = .fetchingInfo

        Task {
            do {
                // 1. 下载 dmg
                print("[BrowserIsolator] 下载 Chrome from \(chromeDownloadURL)")
                let tempDMG = FileManager.default.temporaryDirectory
                    .appendingPathComponent("chrome-\(UUID().uuidString).dmg")
                defer { try? FileManager.default.removeItem(at: tempDMG) }
                try await downloadFile(from: chromeDownloadURL, to: tempDMG)

                // 2. 挂载 dmg 并直接安装
                downloadState = .extracting
                try await Task.detached { try Self.mountAndInstallChrome(from: tempDMG) }.value

                downloadState = .verifying
                try validateChromiumExecutable()
                chromiumReady = true
                downloadState = .idle
                print("[BrowserIsolator] Chrome 安装完成: \(chromiumExePath)")
            } catch {
                print("[BrowserIsolator] 下载失败: \(error)")
                downloadState = .failed(error.localizedDescription)
            }
        }
    }

    func reinstallChromium() {
        guard runningProfiles.isEmpty, stoppingProfiles.isEmpty, startingProfiles.isEmpty else { return }
        do {
            try FileManager.default.createDirectory(at: AppPaths.chromiumDir, withIntermediateDirectories: true)
            chromiumReady = false
            downloadChromium()
        } catch {
            downloadState = .failed(error.localizedDescription)
        }
    }

    func useExistingChromiumIfAvailable() {
        guard isChromiumExecutableReady() else { return }
        chromiumReady = true
        downloadState = .idle
    }

    func openSupportFolder() {
        NSWorkspace.shared.open(AppPaths.supportDir)
    }

    func openProfilesFolder() {
        NSWorkspace.shared.open(AppPaths.profilesDir)
    }

    func openChromiumFolder() {
        NSWorkspace.shared.open(AppPaths.chromiumDir)
    }

    func copySupportPath() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(AppPaths.supportDir.path, forType: .string)
    }

    // MARK: - 下载私有方法

    private func downloadFile(from urlString: String, to destination: URL) async throws {
        guard let url = URL(string: urlString) else { throw URLError(.badURL) }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let task = URLSession.shared.downloadTask(with: url) { tempURL, response, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let tempURL else {
                    continuation.resume(throwing: URLError(.cannotCreateFile))
                    return
                }
                if let http = response as? HTTPURLResponse,
                   !(200...299).contains(http.statusCode) {
                    continuation.resume(throwing: BrowserError.downloadFailed("HTTP \(http.statusCode)"))
                    return
                }
                if let mimeType = response?.mimeType,
                   !mimeType.localizedCaseInsensitiveContains("diskimage"),
                   !mimeType.localizedCaseInsensitiveContains("octet-stream") {
                    continuation.resume(throwing: BrowserError.downloadFailed("返回内容不是 DMG（\(mimeType)）"))
                    return
                }
                do {
                    try? FileManager.default.removeItem(at: destination)
                    try FileManager.default.moveItem(at: tempURL, to: destination)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }

            // 进度观测
            let observation = task.progress.observe(\.fractionCompleted) { [weak self] progress, _ in
                let fraction = progress.fractionCompleted
                Task { @MainActor in
                    self?.downloadState = .downloading(progress: fraction)
                }
            }
            objc_setAssociatedObject(task, "obs", observation, .OBJC_ASSOCIATION_RETAIN)

            task.resume()
        }
    }

    /// 挂载 DMG 并直接安装 Chrome（省去中间拷贝，节省磁盘空间）
    private nonisolated static func mountAndInstallChrome(from dmgPath: URL) throws {
        let fm = FileManager.default
        let mountPoint = fm.temporaryDirectory
            .appendingPathComponent("chrome-mount-\(UUID().uuidString)")

        // 挂载 dmg
        let mountProcess = Process()
        mountProcess.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        mountProcess.arguments = ["attach", dmgPath.path, "-readonly", "-nobrowse", "-mountpoint", mountPoint.path]
        mountProcess.standardOutput = nil
        mountProcess.standardError = nil
        try mountProcess.run()
        mountProcess.waitUntilExit()

        guard mountProcess.terminationStatus == 0 else {
            throw NSError(domain: "BrowserIsolator", code: 4, userInfo: [
                NSLocalizedDescriptionKey: "挂载安装包失败"
            ])
        }

        defer {
            // 卸载 dmg（即使后续操作失败也要卸载）
            let unmountProcess = Process()
            unmountProcess.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            unmountProcess.arguments = ["detach", mountPoint.path, "-force"]
            unmountProcess.standardOutput = nil
            unmountProcess.standardError = nil
            try? unmountProcess.run()
            unmountProcess.waitUntilExit()
        }

        let sourceApp = mountPoint.appendingPathComponent("Google Chrome.app")
        guard fm.fileExists(atPath: sourceApp.path) else {
            throw NSError(domain: "BrowserIsolator", code: 5, userInfo: [
                NSLocalizedDescriptionKey: "安装包中找不到 Google Chrome.app"
            ])
        }

        // 直接从挂载点安装到目标目录
        let targetDir = AppPaths.chromiumDir
        let targetApp = targetDir.appendingPathComponent("Google Chrome.app")
        let backupDir = AppPaths.supportDir.appendingPathComponent("Chromium.backup")

        // 备份旧版本
        try? fm.removeItem(at: backupDir)
        if fm.fileExists(atPath: targetDir.path) {
            try fm.moveItem(at: targetDir, to: backupDir)
        }

        do {
            try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
            try fm.copyItem(at: sourceApp, to: targetApp)
            
            let xattrProcess = Process()
            xattrProcess.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
            xattrProcess.arguments = ["-dr", "com.apple.quarantine", targetApp.path]
            try? xattrProcess.run()
            xattrProcess.waitUntilExit()

            let executable = targetApp.appendingPathComponent("Contents/MacOS/Google Chrome")
            guard fm.isExecutableFile(atPath: executable.path) else {
                throw BrowserError.chromiumNotReady("Google Chrome 可执行文件不可用")
            }
            // 安装成功，删除备份
            try? fm.removeItem(at: backupDir)
        } catch {
            // 安装失败，恢复备份
            try? fm.removeItem(at: targetDir)
            if fm.fileExists(atPath: backupDir.path) {
                try fm.moveItem(at: backupDir, to: targetDir)
            }
            throw error
        }
    }

    private func isChromiumExecutableReady() -> Bool {
        (try? validateChromiumExecutable()) != nil
    }

    private func validateChromiumExecutable() throws {
        let path = chromiumExePath
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else {
            throw BrowserError.chromiumNotReady("找不到 Google Chrome 可执行文件")
        }
        guard fm.isExecutableFile(atPath: path) else {
            throw BrowserError.chromiumNotReady("Google Chrome 可执行文件没有执行权限")
        }
    }

    private nonisolated static func waitForProcessExit(_ process: Process, pid: pid_t, timeout: TimeInterval) async {
        await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                process.waitUntilExit()
                return true
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                return false
            }

            let exited = await group.next() ?? false
            group.cancelAll()
            if !exited, process.isRunning {
                kill(pid, SIGKILL)
            }
        }
    }

    private func ensureProfileDirs() {
        try? FileManager.default.createDirectory(at: AppPaths.profilesDir, withIntermediateDirectories: true)
        for p in config.profiles {
            try? FileManager.default.createDirectory(
                at: AppPaths.profilesDir.appendingPathComponent(p.folder),
                withIntermediateDirectories: true
            )
        }
    }

    /// 启动时扫描各环境的磁盘占用和最后使用时间
    private func scanProfileInfo() {
        let folders = config.profiles.map { $0.folder }
        profileScanGeneration &+= 1
        let generation = profileScanGeneration
        Task.detached(priority: .utility) { [weak self] in
            var sizes: [String: Int64] = [:]
            var lastUsed: [String: Date] = [:]

            for folder in folders {
                let isCurrentGeneration = await MainActor.run { [weak self] in
                    self?.profileScanGeneration == generation
                }
                guard isCurrentGeneration == true else { return }
                let dir = AppPaths.profilesDir.appendingPathComponent(folder)
                let dirPath = dir.path
                let fm = FileManager.default

                if let attrs = try? fm.attributesOfItem(atPath: dirPath),
                   let date = attrs[.modificationDate] as? Date {
                    lastUsed[folder] = date
                } else {
                    lastUsed[folder] = nil
                }

                // 直接重算目录大小，不依赖 modificationDate 做不可靠的深层变更缓存
                let size = Self.directorySize(at: dirPath)
                sizes[folder] = size
            }

            await MainActor.run { [weak self] in
                guard let self else { return }
                guard self.profileScanGeneration == generation else { return }
                for profile in self.config.profiles {
                    if let date = profile.lastUsed {
                        lastUsed[profile.folder] = date
                    }
                }
                for (folder, date) in self.profileLastUsed {
                    if let scanned = lastUsed[folder] {
                        lastUsed[folder] = max(scanned, date)
                    } else {
                        lastUsed[folder] = date
                    }
                }
                self.profileSizes = sizes
                self.profileLastUsed = lastUsed
            }
        }
    }

    private nonisolated static func directorySize(at path: String) -> Int64 {
        let fm = FileManager.default
        guard let subpaths = try? fm.subpathsOfDirectory(atPath: path) else { return 0 }
        var total: Int64 = 0
        for sub in subpaths {
            let fullPath = (path as NSString).appendingPathComponent(sub)
            if let attrs = try? fm.attributesOfItem(atPath: fullPath),
               let type = attrs[.type] as? FileAttributeType, type == .typeRegular,
               let size = attrs[.size] as? Int64 {
                total += size
            }
        }
        return total
    }
}

// Automation reuses this manager; it never reloads or rewrites configuration independently.
extension BrowserManager {
  var automationCLIPath: String {
    Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("isolator").path ?? ""
  }
  var automationCLIAvailable: Bool { FileManager.default.isExecutableFile(atPath: automationCLIPath) }
  var automationMCPConfiguration: String {
    let config: J = ["mcpServers": ["isolator": ["command": .str(automationCLIPath), "args": ["mcp", "serve"]]]]
    return config.text()
  }
  func automationDiagnostics() async -> J {
    var result: J = ["serviceReachable": false, "cliPath": .str(automationCLIPath),
                     "cliAvailable": .bool(automationCLIAvailable), "endpoint": .str(LocalTransport.socketPath),
                     "profileCount": .int(config.profiles.count), "configurationChanged": false]
    if let automationListenerError { result["listenerError"] = .str(automationListenerError) }
    do {
      let reply = try await Task.detached(priority: .utility) {
        try LocalTransport.request(["id": .str(UUID().uuidString), "operation": "system.capabilities", "params": [:]], timeout: 3)
      }.value
      result["serviceReachable"] = reply["ok"]
      result["protocol"] = reply["result"]["protocol"]
      if !reply["ok"].b { result["error"] = reply["error"] }
    } catch { result["error"] = .str(error.localizedDescription) }
    return result
  }
  private func startAutomationService() {
    let broker = AutomationBroker { [weak self] op, p in
      guard let self else { throw AutomationError("app_stopping", "Application is stopping") }
      return try await self.automationProfile(op, p)
    }
    let server = AutomationServer { request in await broker.handle(request) }
    do {
      try server.start()
      automationBroker = broker
      automationServer = server
      automationListenerError = nil
    } catch {
      automationListenerError = error.localizedDescription
      NSLog("[BrowserIsolator] Automation listener unavailable: %@", error.localizedDescription)
    }
  }
  func stopAutomationService() {
    automationServer?.stop()
    automationServer = nil
    let broker = automationBroker
    automationBroker = nil
    Task { await broker?.shutdown() }
  }
  private func automationInfo(_ profile: Profile) -> J {
    let running = processes[profile.folder]?.isRunning == true
    var result: J = [
      "profile": .str(profile.folder), "name": .str(profile.displayName), "running": .bool(running),
      "starting": .bool(startingProfiles.contains(profile.folder)),
      "stopping": .bool(stoppingProfiles.contains(profile.folder)),
      "debugEnabled": .bool(profile.collectorDebugEnabled || profile.fingerprintEnabled),
      "collectorDebugEnabled": .bool(profile.collectorDebugEnabled),
      "variationEnabled": .bool(profile.fingerprintEnabled), "browserReady": .bool(chromiumReady),
    ]
    if running {
      result["generation"] = .str(automationGenerations[profile.folder] ?? "")
      result["pid"] = .int(Int(processes[profile.folder]!.processIdentifier))
      if let port = debugPorts[profile.folder] {
        result["port"] = .int(port)
        result["endpoint"] = .str("http://127.0.0.1:\(port)")
      }
    }
    if let error = profileErrors[profile.folder] { result["lastError"] = .str(error) }
    return result
  }
  private func automationProfile(_ op: String, _ p: J) async throws -> J {
    if op == "profile.list" {
      let offset = min(max(0, p["offset"].i), config.profiles.count)
      let limit = min(max(p["limit"].i == 0 ? 40 : p["limit"].i, 1), 500)
      let selected = Array(config.profiles.dropFirst(offset).prefix(limit))
      return [
        "profiles": .array(selected.map(automationInfo)), "total": .int(config.profiles.count),
        "offset": .int(offset),
        "nextOffset": offset + selected.count < config.profiles.count
          ? .int(offset + selected.count) : nil,
      ]
    }
    guard let profile = config.profiles.first(where: { $0.folder == p["profile"].s }) else {
      throw AutomationError("profile_not_found", "Select a folder returned by profile list")
    }
    if !p["generation"].s.isEmpty && p["generation"].s != automationGenerations[profile.folder] {
      throw AutomationError("stale_session", "Browser instance changed")
    }
    if op == "profile.start" {
      guard chromiumReady else {
        throw AutomationError(
          "browser_not_ready", "Browser is not ready; use the app to complete browser setup")
      }
      guard !stoppingProfiles.contains(profile.folder) else {
        throw AutomationError("profile_stopping", "Wait for the current stop to finish")
      }
      startProfile(profile)
      guard processes[profile.folder]?.isRunning == true else {
        throw AutomationError(
          "start_failed", profileErrors[profile.folder] ?? "Browser did not start")
      }
    }
    if op == "profile.stop" {
      stopProfile(profile)
      for _ in 0..<70 {
        if processes[profile.folder]?.isRunning != true { break }
        try await Task.sleep(nanoseconds: 100_000_000)
      }
      guard processes[profile.folder]?.isRunning != true else {
        throw AutomationError("stop_timeout", "Browser is still stopping")
      }
    }
    let info = automationInfo(profile)
    if op == "profile.resolve" || op == "profile.endpoint" {
      guard !info["stopping"].b else {
        throw AutomationError("profile_stopping", "Wait for stop to finish")
      }
      guard info["running"].b else {
        throw AutomationError(
          "profile_not_running", "Start this environment in the app or with profile start")
      }
      guard info["port"].i > 0 else {
        throw AutomationError(
          "debug_disabled",
          "Enable collection/debug mode in the app, then restart this environment; automation does not change modes"
        )
      }
    }
    if op == "profile.doctor" {
      var result = info
      result["readyForPageTools"] = .bool(info["running"].b && info["port"].i > 0)
      result["configurationChanged"] = false
      return result
    }
    return info
  }
}
