import SwiftUI

struct DiagnosticsScreen: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject var diagnostics: DiagnosticsModel
    @StateObject private var network = LiveNetworkModel()
    @StateObject private var direct = DirectTelephonyModel()
    @ViewState<Bool> private var visible = false
    @ViewState<DiagnosticMode> private var selectedMode = .registration
    private let registration: [DiagnosticMetric] = [.registration, .network, .roaming, .imsVoice, .imsWiFi, .imsServices]
    private let radio: [DiagnosticMetric] = [.rsrp, .sinr]
    private let service: [DiagnosticMetric] = [.volteCapability, .vowifiCapability, .vonrCapability, .saSetting, .epdg, .ikeState, .ikeError]
    private let call: [DiagnosticMetric] = [.callNetwork, .sdpCodec]
    private var measuredSlots: [String] { diagnostics.slots.filter { slot in diagnostics.readings.values.contains { $0.slot == slot } } }

    var body: some View {
        Group {
            List {
                Section {
                    ValueRow(title: "数据传输线路", value: network.radio.dataTechnology ?? "iOS未报告网络类型")
                    if !network.radio.otherTechnologies.isEmpty {
                        ValueRow(title: "其他蜂窝线路", value: network.radio.otherTechnologies.joined(separator: ", "))
                    }
                    ValueRow(title: "网络路由", value: network.route)
                } header: { Text("当前 iPhone") } footer: {
                    Text("iOS数据自动更新。网络路由考虑VPN；这不是互联网访问验证。")
                }
                Section {
                    if direct.running { ProgressView(direct.phase) }
                    else { Text(direct.phase).font(.subheadline).foregroundStyle(.secondary) }
                    Button { direct.refresh() } label: { Label("刷新状态", systemImage: "arrow.clockwise") }
                        .disabled(direct.waitingForCall)
                    if !direct.running {
                        ShareLink(item: diagnostics.report + "\n\n" + direct.report) {
                            Label("分享报告", systemImage: "square.and.arrow.up")
                        }.disabled(diagnostics.running)
                    }
                } header: { Text("直接读取状态") } footer: {
                    Text("无需pairing和VPN。屏幕打开时每15秒更新。IMS连接本身不证明语音已注册或VoLTE/VoWiFi可用。")
                }
                ForEach([0, 1, 2], id: \.self) { slot in
                    let values = direct.readings.filter { $0.slot == slot }
                    if !values.isEmpty {
                        Section {
                            ForEach(values.filter { $0.status == .value }) { reading in
                                ValueRow(title: reading.metric.title, value: reading.text)
                            }
                            if !values.contains(where: { $0.status == .value }) {
                                Text("此线路数据不可用").foregroundStyle(.secondary)
                            }
                            if values.contains(where: { $0.status != .value }) {
                                DisclosureGroup("iOS 响应") {
                                    ForEach(values.filter { $0.status != .value }) { reading in
                                        ValueRow(title: reading.metric.title, value: reading.text)
                                    }
                                }
                            }
                        } header: { Text(slot == 0 ? "蜂窝网络服务" : "SIM \(slot) · 当前状态") } footer: {
                            if let date = values.map(\.date).min() {
                                Text("已读取:" + date.formatted(date: .omitted, time: .standard))
                            }
                        }
                    }
                }
                Section {
                    Picker("验证", selection: $selectedMode) {
                        ForEach(DiagnosticMode.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented).disabled(diagnostics.running)
                    Text((diagnostics.running ? diagnostics.mode : selectedMode).instructions)
                        .font(.subheadline).foregroundStyle(.secondary)
                    if diagnostics.running {
                        ProgressView(diagnostics.phase)
                        Button { diagnostics.stop() } label: { Label("停止", systemImage: "stop.fill") }
                            .buttonStyle(CarrierActionStyle(prominent: false)).disabled(diagnostics.stopping)
                        if diagnostics.stats.commCenter > 0 {
                            Label("正在接收连接事件", systemImage: "waveform.path").font(.subheadline)
                        } else if diagnostics.stats.total > 0 {
                            Text("日志已连接，等待连接事件…").font(.subheadline).foregroundStyle(.secondary)
                        }
                    } else {
                        Button { model.startDiagnostics(mode: selectedMode) } label: { Label("收集日志", systemImage: "waveform.path.ecg") }
                            .buttonStyle(CarrierActionStyle()).disabled(model.busy || !model.hasPairing)
                        if diagnostics.ended != nil { Text(diagnostics.phase).font(.subheadline).foregroundStyle(.secondary) }
                    }
                    if !model.hasPairing {
                        Text("要读取日志，请在「安装」页添加 pairing 并开启 LocalDevVPN。").font(.footnote).foregroundStyle(.secondary)
                    }
                    if let error = diagnostics.error { Text(error).font(.footnote).foregroundStyle(.red) }
                } header: { Text("IMS与通话日志") } footer: {
                    Text("收集新事件最长 90 秒。系统隐藏的值应用无法获取。")
                }
                if diagnostics.ended != nil && diagnostics.stats.commCenter > 0 {
                    Section {
                        ForEach([DiagnosticMetric.imsVoice, .imsWiFi, .rsrp, .sinr, .sdpCodec]) { metric in
                            ValueRow(title: metric.title, value: (diagnostics.stats.coverage[metric] ?? DiagnosticFieldCoverage()).status)
                        }
                    } header: { Text("指标可用性") } footer: {
                        Text("“iOS已隐藏”表示该字段值被隐藏。“无结果”表示有事件，但未提取到明确指标。")
                    }
                }
                if !diagnostics.profiles.isEmpty {
                    Section {
                        ForEach(diagnostics.profiles.keys.sorted(), id: \.self) { slot in
                            ValueRow(title: slotTitle(slot), value: diagnostics.profiles[slot] ?? "")
                        }
                    } header: { Text("已安装的配置文件") } footer: {
                        Text("已从iPhone读取。配置文件功能可在库中查看。")
                    }
                }
                ForEach(measuredSlots, id: \.self) { slot in
                    Section {
                        metricRows(registration + radio + call, slot: slot)
                        if service.contains(where: { diagnostics.reading($0, slot: slot) != nil }) {
                            DisclosureGroup("更多") { metricRows(service, slot: slot) }
                        }
                    } header: { Text(slotTitle(slot) + "· 通信事件") } footer: {
                        Text("最近收到的事件，时间显示在数值下方，服务支持和 SIP/SDP 参数不能确认通话质量。")
                    }
                }
                if diagnostics.ended != nil && !diagnostics.stats.hasDetailedMetrics {
                    Section {
                        Label("无详细指标", systemImage: "info.circle")
                        Text("本次会话日志中没有识别到的 IMS、信号或通话参数，iOS 的直接应答显示在上方，更多测量可在 Field Test 中查看。").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Section {
                    Button {
                        UIPasteboard.general.setItems([["public.utf8-plain-text": "*3001#12345#*"]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                    } label: { Label("复制 Field Test 代码", systemImage: "doc.on.doc") }
                } footer: { Text("在“电话”应用中输入代码并点按呼叫。") }
                if diagnostics.started != nil || diagnostics.ended != nil {
                    Section {
                        DisclosureGroup("验证详情") {
                            if let device = diagnostics.deviceDescription { Text(device).font(.subheadline) }
                            ValueRow(title: "日志事件", value: String(diagnostics.stats.total))
                            ValueRow(title: "连接事件", value: String(diagnostics.stats.commCenter))
                            ValueRow(title: "隐藏值", value: String(diagnostics.stats.redacted))
                            ValueRow(title: "含已识别指标", value: String(diagnostics.stats.parsed))
                            ValueRow(title: "重连尝试次数", value: String(diagnostics.stats.reconnectAttempts))
                            ShareLink(item: diagnostics.report + "\n\n" + direct.report) { Label("分享报告", systemImage: "square.and.arrow.up") }
                                .disabled(diagnostics.running)
                        }
                    } footer: { Text("报告包含系统版本、计数器、服务状态和错误代码，不含 SIM 号码和日志内容。") }
                }
                CreditsSection()
            }
            .carrierScreen().navigationTitle("技术报告").navigationBarTitleDisplayMode(.inline)
            .onAppear { visible = true; network.start(); direct.start() }
            .onDisappear { visible = false; network.stop(); direct.stop() }
            .onChange(of: scenePhase) { _, phase in
                guard visible else { return }
                if phase == .active { network.start(); direct.start() } else { network.stop(); direct.stop() }
            }
        }
    }
    private func slotTitle(_ slot: String) -> String {
        slot == "kOne" ? "SIM 1" : slot == "kTwo" ? "SIM 2" : "未识别 SIM"
    }
    @ViewBuilder private func metricRows(_ metrics: [DiagnosticMetric], slot: String) -> some View {
        ForEach(metrics.filter { diagnostics.reading($0, slot: slot) != nil }) { metric in
            if let reading = diagnostics.reading(metric, slot: slot) {
                VStack(alignment: .leading, spacing: 5) {
                    ValueRow(title: metric.title, value: reading.value)
                    Text((reading.timestampIsReceipt ? "已获取:" : "事件:") + reading.date.formatted(date: .abbreviated, time: .standard))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }.padding(.vertical, 3)
            }
        }
    }
}
