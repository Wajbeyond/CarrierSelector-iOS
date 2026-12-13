import UIKit
import Combine

final class DiagnosticsModel: ObservableObject {
    @Published private(set) var mode = DiagnosticMode.registration
    @Published private(set) var running = false
    @Published private(set) var stopping = false
    @Published private(set) var phase = "可开始验证"
    @Published private(set) var readings: [String: DiagnosticReading] = [:]
    @Published private(set) var stats = DiagnosticStreamStats()
    @Published private(set) var started: Date?
    @Published private(set) var ended: Date?
    @Published private(set) var deviceDescription: String?
    @Published private(set) var profiles: [String: String] = [:]
    @Published private(set) var error: String?
    private var session: DiagnosticSession?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    func begin(mode: DiagnosticMode) -> DiagnosticSession {
        self.mode = mode
        let token = DiagnosticSession()
        session = token; running = true; stopping = false; error = nil
        readings = [:]; stats = DiagnosticStreamStats(); started = nil; ended = nil; profiles = [:]; deviceDescription = nil
        phase = "正在连接 iPhone…"
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "通信诊断") { [weak self] in
            DispatchQueue.main.async {
                self?.stop(message: "iOS 限制了后台运行。请返回应用重新验证。")
            }
        }
        return token
    }
    func attached(_ snapshot: DeviceSnapshot, token: DiagnosticSession) {
        guard session === token else { return }
        deviceDescription = "\(snapshot.product) · iOS \(snapshot.version)"
        profiles = Dictionary(uniqueKeysWithValues: snapshot.lines.map { ($0.id, "\($0.bundleID.replacingOccurrences(of: "com.apple.", with: "")) · \($0.version)") })
        phase = "正在连接诊断…"
    }
    func collecting(token: DiagnosticSession) {
        guard session === token else { return }
        if started == nil { started = Date() }; phase = stopping ? "正在停止…" : "获取数据…"
    }
    func reconnecting(token: DiagnosticSession) {
        guard session === token, !stopping else { return }
        phase = "正在恢复连接…"
    }
    func update(_ values: [DiagnosticReading], stats: DiagnosticStreamStats, token: DiagnosticSession) {
        guard session === token else { return }
        for value in values where readings[value.id].map({ $0.date <= value.date }) ?? true {
            readings[value.id] = value
        }
        self.stats = stats
    }
    func stop(message: String = "正在停止…") {
        guard running else { return }
        stopping = true; phase = message; session?.stop()
    }
    func finish(token: DiagnosticSession, error: Error?) {
        guard session === token else { return }
        self.error = error?.localizedDescription
        running = false; stopping = false; ended = Date()
        phase = error != nil ? "连接已中断" : stats.explanation
        session = nil
        if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask); backgroundTask = .invalid }
    }
    var report: String {
        ["CarrierSelector " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""),
         deviceDescription ?? "未读取设备", phase,
         "事件总数：\(stats.total)", "CommCenter: \(stats.commCenter)",
         "隐藏值：\(stats.redacted)", "已识别事件：\(stats.parsed)",
         "日期无效：\(stats.invalidTimestamps)", "模式：\(mode.rawValue)",
         "重连次数：\(stats.reconnectAttempts)",
         "字段：" + Set(readings.values.map { $0.metric.rawValue }).sorted().joined(separator: ", "),
         "字段状态 (提及 / 隐藏 / 已识别):",
         DiagnosticMetric.allCases.map { metric in
             let value = stats.coverage[metric] ?? DiagnosticFieldCoverage()
             return "\(metric.rawValue): \(value.seen) / \(value.redacted) / \(value.decoded)"
         }.joined(separator: "\n")].joined(separator: "\n")
    }
    func reading(_ metric: DiagnosticMetric, slot: String) -> DiagnosticReading? { readings[slot + "." + metric.rawValue] }
    var slots: [String] {
        let known = Set(profiles.keys).union(readings.values.map(\.slot))
        return ["kOne", "kTwo", DiagnosticParser.general].filter { known.contains($0) }
    }
}
