import UIKit
import CryptoKit
import Combine

enum AppTab: Hashable { case installation, profiles, help }

final class AppModel: ObservableObject {
    static let shared = AppModel()
    @Published var selectedTab: AppTab = .installation
    @Published private(set) var profilesNavigationID = UUID()
    @Published private(set) var installationNavigationID = UUID()
    @Published private(set) var selectedProfile: CarrierProfile?
    @Published private(set) var selectionNotice: String?
    @Published private(set) var verification: ProfileVerification?
    @Published private(set) var connectionFailure: ConnectionFailure?
    @Published private(set) var downloadProgress: DownloadProgress?
    @Published private(set) var downloadRetryAvailable = false
    @Published private(set) var downloadMessage: String?
    @Published private(set) var downloadCanResume = false
    private let resumeStore = CatalogResumeStore(file: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("catalog-resume.plist"))
    private var downloader: CatalogDownload?
    private var downloadID: UUID?
    private let draftStore = InstallationDraftStore(defaults: .standard)
    private var draft = InstallationDraft()
    @Published private(set) var verifiedReceipt: InstallReceipt?
    let catalog = CatalogStore()
    let pairing = PairingCoordinator()
    let diagnostics = DiagnosticsModel()
    @Published private(set) var hasPairing = PairingStore.exists
    private let worker = DispatchQueue(label: "dev.carrierselector.transport", qos: .userInitiated)
    @Published private(set) var device: DeviceSnapshot?
    @Published private(set) var busy = false
    @Published private(set) var status = "连接您的 iPhone"
    @Published private(set) var lastError: String?
    @Published private(set) var receipt: InstallReceipt?
    @Published private(set) var receiptUnreadable = false
    let events = PassthroughSubject<OperationEvent, Never>()
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    @Published private(set) var selectedLineID: String?
    var selectedLine: SIMLine? { device?.lines.first(where: { $0.id == selectedLineID }) }
    private let receiptURL: URL

    private init() {
        let preferences = UserDefaults.standard
        if preferences.object(forKey: "profiles.operatorAutomatic") == nil {
            preferences.set(preferences.object(forKey: "profiles.russianOperator") == nil, forKey: "profiles.operatorAutomatic")
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        receiptURL = support.appendingPathComponent("pending-install.json")
        if FileManager.default.fileExists(atPath: receiptURL.path) {
            do { receipt = try JSONDecoder().decode(InstallReceipt.self, from: Data(contentsOf: receiptURL)) }
            catch { receiptUnreadable = true; lastError = "无法读取上次安装状态。已阻止新的发送。" }
        }
        if receipt != nil { status = "重启后等待验证配置文件" }
        downloadCanResume = resumeStore.load(url: CatalogStore.archiveURL, digest: CatalogStore.digest) != nil
        if downloadCanResume { downloadRetryAvailable = true; downloadMessage = "有未完成的安装包下载。" }
        draft = draftStore.load()
        selectedProfile = draft.profile(in: catalog.profiles)
        if draft.profilePath != nil && selectedProfile == nil {
            selectionNotice = "保存的配置文件在配置文件库中已不存在。请选择其他。"
        }
    }
    static func hash(_ text: String) -> String { SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined() }
    private func begin(_ message: String, keepsBackgroundTime: Bool = true) -> Bool {
        guard !busy else { return false }
        busy = true; status = message; lastError = nil; connectionFailure = nil
        downloadRetryAvailable = false
        if keepsBackgroundTime { backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Carrier operation") }
        return true
    }
    private func finish(_ message: String, error: Error? = nil) {
        busy = false; status = message; lastError = error?.localizedDescription
        connectionFailure = error as? ConnectionFailure
        if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask); backgroundTask = .invalid }
    }
    func pairingChanged() {
        device = nil; selectedLineID = nil; verifiedReceipt = nil; verification = nil
        hasPairing = PairingStore.exists
        status = hasPairing ? "Pairing已保存。请开启LocalDevVPN。" : "创建或导入 Remote Pairing。"
        lastError = nil; connectionFailure = nil
    }
    func startAutomaticPairing() {
        guard !receiptUnreadable, begin("正在iPhone上创建pairing…", keepsBackgroundTime: false) else { return }
        pairing.start(expectedDeviceHash: receipt?.deviceHash) { [weak self] result in
            guard let self else { return }
            self.hasPairing = PairingStore.exists
            switch result {
            case .success(let snapshot):
                self.adopt(snapshot)
                self.finish("Pairing已创建。可以连接。")
            case .failure(let error):
                if error is CancellationError { self.finish("配对已取消，已保存的 pairing 未更改。") }
                else { self.finish("创建 pairing 失败，已保存的 pairing 未更改。", error: error) }
            }
        }
    }
    private func adopt(_ snapshot: DeviceSnapshot) {
        device = snapshot
        selectionNotice = nil
        if let receipt {
            let lines = snapshot.lines.filter { receipt.matches(device: snapshot, line: $0) }
            selectedLineID = lines.count == 1 ? lines.first?.id : nil
        } else if draft.deviceHash != nil {
            selectedLineID = draft.lineID(on: snapshot)
            if selectedLineID == nil { selectionNotice = "在此 iPhone 上未找到已保存的 SIM，请重新选择线路。" }
        } else {
            selectedLineID = snapshot.lines.first?.id
            saveDraft()
        }
    }
    func selectLine(_ id: String) {
        guard !busy, let device, let line = device.lines.first(where: { $0.id == id }) else { return }
        selectedLineID = line.id
        selectionNotice = nil
        saveDraft()
    }
    private func saveDraft() {
        draft.profilePath = selectedProfile?.path
        draft.profileIdentifier = selectedProfile?.identifier
        draft.profileVersion = selectedProfile?.version
        if let device, let line = selectedLine { draft.select(line: line, device: device) }
        draftStore.save(draft)
    }
    func connect(restartConfirmed: Bool = false) {
        guard begin("通过 LocalDevVPN 连接…") else { return }
        verifiedReceipt = nil; verification = nil
        let pending = receipt
        worker.async {
            do {
                let snapshot = try PairingStore.withFile { try DeviceTransport(pairingURL: $0).snapshot() }
                let result = pending.map { ProfileVerification(receipt: $0, device: snapshot, restartConfirmed: restartConfirmed) }
                if result?.confirmed == true { try FileManager.default.removeItem(at: self.receiptURL) }
                DispatchQueue.main.async {
                    self.adopt(snapshot)
                    self.verification = result
                    if result?.confirmed == true {
                        self.receipt = nil
                        self.verifiedReceipt = pending
                        self.selectedProfile = nil
                        self.saveDraft()
                        self.events.send(OperationEvent(title: pending?.targetID ?? "配置文件", detail: pending?.isRestore == true ? "重置后系统默认运营商已激活" : "当前配置文件及版本已确认", date: Date(), context: pending.map { OperationContext(receipt: $0, line: result?.active, active: result?.active) }))
                    } else if let result, restartConfirmed {
                        let active = result.active.map { " · 当前生效 \($0.bundleID) \($0.version)" } ?? ""
                        self.events.send(OperationEvent(title: pending?.targetID ?? "验证", detail: result.title + active, date: Date(), context: pending.map { OperationContext(receipt: $0, line: result.active, active: result.active) }))
                    }
                    self.finish(result?.title ?? "iPhone 已连接 · 已读取数据")
                }
            } catch { DispatchQueue.main.async { self.device = nil; self.finish("连接失败", error: error) } }
        }
    }
    func downloadCatalog() {
        guard begin("下载安装包…") else { return }
        let id = UUID()
        downloadID = id; downloadProgress = DownloadProgress(); downloadRetryAvailable = false; downloadMessage = nil
        let catalog = self.catalog
        let resumeStore = self.resumeStore
        let resumeData = resumeStore.load(url: CatalogStore.archiveURL, digest: CatalogStore.digest)
        let download = CatalogDownload(accept: { try catalog.acceptDownload($0) }, progress: { [weak self] progress in
            DispatchQueue.main.async {
                guard let self, self.downloadID == id, self.downloadProgress?.phase != .cancelling else { return }
                self.downloadProgress = progress
                self.status = progress.phase == .validating ? "正在验证已下载的安装包…" : "下载安装包…"
            }
        }, resumeDataReceived: { data in
            resumeStore.save(data, url: CatalogStore.archiveURL, digest: CatalogStore.digest)
        }, completion: { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.downloadID == id else { return }
                self.downloadID = nil; self.downloader = nil; self.downloadProgress = nil
                self.downloadCanResume = resumeStore.load(url: CatalogStore.archiveURL, digest: CatalogStore.digest) != nil
                switch result {
                case .success: self.finish("安装包已下载")
                case .failure(let error):
                    self.downloadRetryAvailable = true
                    self.downloadMessage = error is CancellationError ? (self.downloadCanResume ? "下载已暂停。" : "下载已停止。无法继续。") : "安装包未下载。" + error.localizedDescription
                    if error is CancellationError { self.finish(self.downloadCanResume ? "下载已暂停" : "下载已停止") }
                    else { self.finish("安装包下载失败", error: error) }
                }
            }
        })
        downloader = download
        download.start(url: CatalogStore.archiveURL, resumeData: resumeData)
    }
    func restartCatalogDownload() {
        guard !busy else { return }
        resumeStore.clear(); downloadCanResume = false
        downloadCatalog()
    }
    func cancelCatalogDownload() {
        guard downloader?.cancel() == true else { return }
        downloadProgress?.phase = .cancelling
        status = "正在停止下载…"
    }
    func startDiagnostics(mode: DiagnosticMode = .registration) {
        guard hasPairing, begin("正在连接诊断…", keepsBackgroundTime: false) else { return }
        let token = diagnostics.begin(mode: mode)
        let expectedUDID = device?.udid
        worker.async {
            var latest: [String: DiagnosticReading] = [:]
            var stats = DiagnosticStreamStats()
            var lastDelivery = DispatchTime.now().uptimeNanoseconds
            var failure: Error?
            let collector = DiagnosticCollector()
            var deadline: Date?
            var retry = DiagnosticReconnectPolicy()
            var connectedUDID = expectedUDID
            do {
                try PairingStore.withFile { pairing in
                    while !token.isStopped {
                        do {
                            if let deadline, Date() >= deadline { token.stop(); break }
                            let transport = try DeviceTransport(pairingURL: pairing)
                            if token.isStopped { break }
                            let snapshot = try transport.snapshot()
                            if let connectedUDID, snapshot.udid != connectedUDID {
                                failure = CarrierError.message("已连接另一台 iPhone。请重新读取设备。"); break
                            }
                            connectedUDID = snapshot.udid
                            if token.isStopped { break }
                            DispatchQueue.main.async { self.diagnostics.attached(snapshot, token: token) }
                            let duration = deadline.map { max(0, $0.timeIntervalSinceNow) } ?? 90
                            try transport.diagnose(session: token, collector: collector, duration: duration, ready: {
                                if deadline == nil { deadline = Date().addingTimeInterval(90) }
                                retry.recovered()
                                DispatchQueue.main.async { self.diagnostics.collecting(token: token) }
                            }, receive: { values, received in
                                for value in values where latest[value.id].map({ $0.date <= value.date }) ?? true { latest[value.id] = value }
                                stats = received
                                let now = DispatchTime.now().uptimeNanoseconds
                                if now - lastDelivery > 250_000_000 {
                                    let batch = Array(latest.values), capturedStats = stats
                                    DispatchQueue.main.async { self.diagnostics.update(batch, stats: capturedStats, token: token) }
                                    lastDelivery = now
                                }
                            })
                            break
                        } catch {
                            if token.isStopped { break }
                            guard retry.shouldRetry(at: Date(), deadline: deadline) else { failure = error; break }
                            collector.beginReconnect(); stats = collector.stats
                            DispatchQueue.main.async { self.diagnostics.reconnecting(token: token) }
                            Thread.sleep(forTimeInterval: 1)
                        }
                    }
                }
            } catch { if !token.isStopped { failure = error } }
            let batch = Array(latest.values), capturedStats = stats, capturedError = failure
            DispatchQueue.main.async {
                self.diagnostics.update(batch, stats: capturedStats, token: token)
                self.diagnostics.finish(token: token, error: capturedError)
                self.finish(capturedError == nil ? "诊断完成" : "诊断不可用", error: capturedError)
            }
        }
    }
    func install(_ profile: CarrierProfile, line: SIMLine) {
        guard let expectedDevice = device, receipt == nil, !receiptUnreadable, begin("正在验证安装包和所选 SIM…") else { return }
        verifiedReceipt = nil; verification = nil
        let recordURL = receiptURL
        worker.async {
            var pending: InstallReceipt?
            do {
                try PairingStore.withFile { pairing in
                    let connection = try DeviceTransport(pairingURL: pairing)
                    let current = try connection.snapshot()
                    guard self.catalog.supports(current) else { throw CarrierError.message("原项目库中无此iPhone型号或主板。") }
                    guard current.udid == expectedDevice.udid,
                          let actualLine = current.lines.first(where: { $0.id == line.id }),
                          actualLine.imsi == line.imsi, actualLine.iccid == line.iccid,
                          current.lines.filter({ $0.selector == line.selector }).count == 1,
                          let selector = actualLine.selector else { throw CarrierError.message("设备或SIM已变化。请重新读取数据。") }
                    guard profile.compatibility(hardware: current.hardware, product: current.product) != 50 else {
                        throw CarrierError.message("配置文件中没有此 iPhone 主板的设置。")
                    }
                    guard actualLine.bundleID.hasPrefix("com.apple."), !actualLine.version.isEmpty else {
                        throw CarrierError.message("无法确定当前激活的运营商配置文件。已取消发送。")
                    }
                    guard actualLine.bundleID != profile.identifier || actualLine.version != profile.version else {
                        throw CarrierError.message("此配置文件已在所选 SIM 上生效。")
                    }
                    if actualLine.bundleID == profile.identifier,
                       profile.version.compare(actualLine.version, options: .numeric) == .orderedAscending {
                        throw CarrierError.message("已阻止安装同一配置文件的旧版本。请先在「安装」页恢复系统默认配置文件。")
                    }
                    let files = try self.catalog.files(for: profile)
                    try connection.install(files: files, selector: selector) {
                        let record = InstallReceipt(deviceHash: Self.hash(current.udid), selectorHash: Self.hash(selector),
                                                    targetID: profile.identifier, targetVersion: profile.version,
                                                    previousID: actualLine.bundleID, previousVersion: actualLine.version, date: Date())
                        try FileManager.default.createDirectory(at: recordURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try JSONEncoder().encode(record).write(to: recordURL, options: [.atomic, .completeFileProtection])
                        pending = record
                    }
                }
                let sent = pending
                DispatchQueue.main.async {
                    self.receipt = sent
                    self.finish("配置文件已发送。请重启 iPhone，启用 LocalDevVPN 并点按“验证安装”。")
                    self.events.send(OperationEvent(title: profile.name, detail: "已发送 · 等待重启后验证", date: Date(), context: sent.map { OperationContext(receipt: $0, line: line) }))
                }
            } catch {
                let uncertain = pending
                DispatchQueue.main.async {
                    self.receipt = uncertain
                    self.finish(uncertain == nil ? "安装未开始" : "发送结果未确认。已禁用自动重试。请重启iPhone并验证配置文件。", error: error)
                    self.events.send(OperationEvent(title: profile.name, detail: uncertain == nil ? "未发送" : "发送结果未知", date: Date(), context: uncertain.map { OperationContext(receipt: $0, line: line) } ?? OperationContext(device: expectedDevice, line: line, target: profile)))
                }
            }
        }
    }
    func showProfiles() {
        profilesNavigationID = UUID()
        selectedTab = .profiles
    }
    func showInstallation() {
        installationNavigationID = UUID()
        selectedTab = .installation
    }
    func choose(_ profile: CarrierProfile) {
        selectedProfile = profile
        verifiedReceipt = nil
        saveDraft()
        showInstallation()
    }
    var installationBlocker: String? {
        guard !receiptUnreadable else { return "无法读取上次操作。新安装已被阻止。" }
        guard receipt == nil else { return "请先在重启后验证上一次安装。" }
        guard let device else { return "连接 iPhone 以选择 SIM。" }
        guard catalog.supports(device) else { return "配置文件库中没有适用于此 iPhone 型号的安装包。" }
        guard let line = selectedLine, line.selector != nil else { return "读取 SIM 数据失败，请刷新连接。" }
        guard let profile = selectedProfile else { return "从配置文件库选择配置文件。" }
        guard profile.compatibility(hardware: device.hardware, product: device.product) != 50 else { return "请选择其他配置文件：此文件不适用于该iPhone型号。" }
        guard profile.identifier != line.bundleID || profile.version != line.version else { return "此配置文件已在所选 SIM 上生效。" }
        if profile.identifier == line.bundleID && profile.version.compare(line.version, options: .numeric) == .orderedAscending {
            return "请先恢复系统默认配置文件，再安装较旧版本。"
        }
        guard catalog.isDownloaded else { return "下载安装包 · 约170 MB。" }
        return nil
    }
    var inferredOperator: RussianOperator? {
        guard selectedLine?.mcc == "250" else { return nil }
        return RussianOperator.inferred(nativeIdentifier: stockProfile?.identifier)
    }
    var stockProfile: CarrierProfile? {
        guard let device, let line = selectedLine else { return nil }
        return catalog.stockProfile(for: line, device: device)
    }
    var canRestoreStock: Bool {
        guard !busy, !receiptUnreadable, catalog.isDownloaded, let device,
              let line = selectedLine, line.selector != nil, stockProfile != nil else { return false }
        guard let receipt else { return true }
        return !receipt.isRestore && receipt.matches(device: device, line: line)
    }
    func restoreStock() {
        guard canRestoreStock, let expectedDevice = device, let expectedLine = selectedLine,
              let expectedProfile = stockProfile, begin("正在准备恢复系统默认配置文件…") else { return }
        verifiedReceipt = nil; verification = nil
        let previousReceipt = receipt
        worker.async {
            var pending: InstallReceipt?
            do {
                try PairingStore.withFile { pairing in
                    let connection = try DeviceTransport(pairingURL: pairing)
                    let current = try connection.snapshot()
                    guard current.udid == expectedDevice.udid,
                          let actual = current.lines.first(where: { $0.id == expectedLine.id }),
                          actual.imsi == expectedLine.imsi, actual.iccid == expectedLine.iccid,
                          let selector = actual.selector,
                          current.lines.filter({ $0.selector == selector }).count == 1,
                          self.catalog.supports(current),
                          let native = self.catalog.stockProfile(for: actual, device: current),
                          native.path == expectedProfile.path else {
                        throw CarrierError.message("设备、SIM 或其系统默认运营商已变更，请重新读取数据。")
                    }
                    if let previousReceipt, !previousReceipt.matches(device: current, line: actual) || previousReceipt.isRestore {
                        throw CarrierError.message("请先在该 SIM 上完成上一操作的验证。")
                    }
                    let source = try self.catalog.files(for: native)
                    let files = try StockReset.files(from: source, expectedIdentifier: native.identifier)
                    try connection.install(files: files, selector: selector) {
                        let record = InstallReceipt(deviceHash: Self.hash(current.udid), selectorHash: Self.hash(selector),
                            targetID: native.identifier, targetVersion: "", previousID: actual.bundleID,
                            previousVersion: actual.version, date: Date(), operation: "restoreStock")
                        try FileManager.default.createDirectory(at: self.receiptURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try JSONEncoder().encode(record).write(to: self.receiptURL, options: [.atomic, .completeFileProtection])
                        pending = record
                    }
                }
                let sent = pending
                DispatchQueue.main.async {
                    self.receipt = sent
                    self.finish("重置安装包已发送。请重启 iPhone，启用 LocalDevVPN 并验证配置文件。")
                    self.events.send(OperationEvent(title: "恢复系统默认配置文件", detail: "已发送至所选SIM · 等待重启和验证", date: Date(), context: sent.map { OperationContext(receipt: $0, line: expectedLine) }))
                }
            } catch {
                let uncertain = pending
                DispatchQueue.main.async {
                    self.receipt = uncertain ?? previousReceipt
                    self.finish(uncertain == nil ? "重置未开始" : "重置结果未知。已禁用重试；请重启iPhone并验证配置文件。", error: error)
                    self.events.send(OperationEvent(title: "恢复系统默认配置文件", detail: uncertain == nil ? "未发送" : "结果未知 · 需要验证", date: Date(), context: uncertain.map { OperationContext(receipt: $0, line: expectedLine) } ?? OperationContext(device: expectedDevice, line: expectedLine, target: expectedProfile, restore: true)))
                }
            }
        }
    }

}
