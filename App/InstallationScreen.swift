import SwiftUI

struct InstallationScreen: View {
    @EnvironmentObject private var model: AppModel
    @ViewState<Bool> private var connection = false
    @ViewState<Bool> private var confirmInstall = false
    @ViewState<Bool> private var confirmRestart = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    OverviewHero(hasPairing: model.hasPairing, device: model.device)
                        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
                if !downloadInBar || model.downloadRetryAvailable { CatalogDownloadSection() }
                if model.busy && model.downloadProgress == nil {
                    Section { ProgressView(model.status) }
                }
                if model.lastError != nil && !model.downloadRetryAvailable {
                    Section { OperationErrorContent(openConnection: { connection = true }) }
                }
                if let notice = model.selectionNotice {
                    Section { Label(notice, systemImage: "info.circle").font(.subheadline) }
                }
                if model.receiptUnreadable {
                    Section {
                        Label("上次操作不可用", systemImage: "exclamationmark.triangle")
                            .font(.headline)
                        Text("无法读取已保存状态，为避免覆盖未完成的操作，新的安装已被阻止。")
                    }
                } else if let pending = model.receipt {
                    verification(pending)
                } else {
                    if let verified = model.verifiedReceipt {
                        Section {
                            Label(verified.isRestore ? "系统默认配置文件已激活" : "安装已确认", systemImage: "checkmark.circle.fill")
                                .font(.headline).foregroundStyle(.green)
                            Text(profileTitle(verified.targetID, version: model.verification?.active?.version ?? verified.targetVersion))
                            if let line = model.verification?.active { Text(line.maskedIdentity).font(.subheadline).foregroundStyle(.secondary) }
                        } footer: { Text("iPhone已报告当前安装包。服务运行情况需另行验证。") }
                    }
                    preparation
                    if model.device != nil { selection }
                }
                if model.device != nil {
                    Section {
                        if let line = model.selectedLine {
                            NavigationLink { CurrentProfileScreen() } label: {
                                ValueRow(title: line.maskedIdentity, value: profileTitle(line.bundleID, version: line.version))
                            }
                        }
                        Button("刷新 iPhone 数据") { model.connect() }.disabled(model.busy)
                        NavigationLink { RestoreProfileScreen() } label: {
                            Label("恢复系统默认配置文件", systemImage: "arrow.uturn.backward")
                        }
                    } header: { Text("当前配置文件") } footer: { Text("上次通过 LocalDevVPN 连接时的数据。") }
                }
                Section {
                    Button { connection = true } label: { Label("连接设置", systemImage: "link") }
                }
            }
            .carrierScreen()
            .navigationTitle("独立5G")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $connection) { ConnectionScreen() }
            .safeAreaInset(edge: .bottom) { primaryAction }
            .alert("安装配置文件?", isPresented: $confirmInstall) {
                Button("安装", role: .destructive) {
                    if let profile = model.selectedProfile, let line = model.selectedLine,
                       model.installationBlocker == nil { model.install(profile, line: line) }
                }
                Button("取消", role: .cancel) { }
            } message: {
                Text("\(model.selectedLine?.maskedIdentity ?? "") → \(model.selectedProfile?.displayName ?? "")，版本 \(model.selectedProfile?.version ?? "")。连接可能中断。发送后请重启 iPhone。")
            }
            .alert("iPhone 已重启?", isPresented: $confirmRestart) {
                Button("验证") { model.connect(restartConfirmed: true) }
                Button("取消", role: .cancel) { }
            } message: { Text("请确认已重启iPhone并再次打开LocalDevVPN。") }
        }
    }

    private var downloadInBar: Bool {
        !model.receiptUnreadable && model.receipt == nil && model.selectedProfile != nil && model.device != nil
    }
    @ViewBuilder private var primaryAction: some View {
        if !model.receiptUnreadable && (model.receipt != nil || (model.selectedProfile != nil && model.device != nil)) {
            VStack(spacing: 8) {
                if let pending = model.receipt {
                    Text(profileTitle(pending.targetID, version: pending.targetVersion)).font(.subheadline.weight(.semibold))
                    Button { confirmRestart = true } label: {
                        if model.busy { ProgressView("请稍候…").tint(.white) }
                        else { Label("验证安装", systemImage: "checkmark.circle") }
                    }.buttonStyle(CarrierActionStyle()).disabled(model.busy || !model.hasPairing)
                } else if let progress = model.downloadProgress {
                    CatalogProgressContent(progress: progress, cancel: model.cancelCatalogDownload)
                } else if let profile = model.selectedProfile {
                    Text("\(model.selectedLine?.maskedIdentity ?? "SIM не выбрана") → \(profile.displayName) · \(profile.version)")
                        .font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    if !model.catalog.isDownloaded {
                        Button(action: model.downloadCatalog) {
                            if model.busy { ProgressView("请稍候…").tint(.white) }
                            else { Label(model.downloadCanResume ? "继续下载" : "下载安装包 · 170 MB", systemImage: "arrow.down.circle") }
                        }.buttonStyle(CarrierActionStyle()).disabled(model.busy)
                    } else {
                        Button { confirmInstall = true } label: {
                            if model.busy { ProgressView("请稍候…").tint(.white) }
                            else { Label("安装配置文件", systemImage: "arrow.down.to.line") }
                        }.buttonStyle(CarrierActionStyle()).disabled(model.busy || model.installationBlocker != nil)
                    }
                }
            }.frame(maxWidth: .infinity).padding().background(.regularMaterial)
        }
    }

    private var preparation: some View {
        Section {
            if let device = model.device {
                Label("iPhone 已连接 · iOS \(device.version)", systemImage: "checkmark.circle")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                StepHeading(number: "1", title: "连接iPhone", detail: "请开启 Wi-Fi 和 LocalDevVPN，以读取 SIM 和当前配置文件。")
                if let profile = model.selectedProfile {
                    Text("已选配置文件：\(profile.displayName) · \(profile.version)").font(.subheadline)
                }
                Button {
                    if model.hasPairing { model.connect() } else { connection = true }
                } label: {
                    Label(model.hasPairing ? "读取 SIM" : "设置连接", systemImage: "link")
                }.buttonStyle(CarrierActionStyle()).disabled(model.busy)
            }
        }
    }

    private var selection: some View {
        Group {
            Section {
                StepHeading(number: "1", title: "选择 SIM", detail: "仅此线路的配置文件会更改。")
                if let device = model.device, !device.lines.isEmpty {
                    Picker("SIM", selection: Binding(get: { model.selectedLine?.id ?? "" }, set: { model.selectLine($0) })) {
                        if model.selectedLine == nil { Text("选择 SIM").tag("") }
                        ForEach(device.lines) { line in Text("\(line.name) · \(line.maskedIdentity)").tag(line.id) }
                    }.disabled(model.busy)
                } else {
                    Text("未找到 SIM。请在蜂窝设置中启用所需线路并刷新数据。")
                }
            }
            Section {
                StepHeading(number: "2", title: "选择配置文件", detail: "选中国电信澳门版开启独立5G开关。")
                if let profile = model.selectedProfile {
                    NavigationLink { ProfileDetail(profile: profile) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(profile.displayName).font(.headline)
                            Text("\(profile.bundleName) · \(profile.version)").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    NavigationLink { ProfilesScreen() } label: {
                        Label("选择其他配置文件", systemImage: "square.grid.2x2")
                    }.disabled(model.busy)
                } else {
                    NavigationLink { ProfilesScreen() } label: {
                        Label("选择配置文件", systemImage: "square.grid.2x2")
                    }.buttonStyle(CarrierActionStyle()).disabled(model.busy)
                }
            }
            if model.selectedProfile != nil {
                Section {
                    StepHeading(number: "3", title: "安装并重启", detail: "请保持 LocalDevVPN 开启，发送期间不要关闭应用。")
                    if let blocker = model.installationBlocker {
                        Text(blocker).font(.subheadline).foregroundStyle(.secondary)
                    }
                } footer: { Text("发送后，这里会出现“验证安装”按钮。") }
            }
        }
    }

    private func verification(_ pending: InstallReceipt) -> some View {
        Section {
            if let result = model.verification, result.outcome != .restartRequired {
                Label(result.title, systemImage: "exclamationmark.circle").font(.title3.bold())
                Text(result.guidance).font(.subheadline).foregroundStyle(.secondary)
            } else {
                StepHeading(number: "3", title: "重启并验证", detail: "发送并不表示配置文件已生效。")
                Text("1. 手动重启 iPhone。\n2. 再次开启 LocalDevVPN。\n3. 返回这里验证安装。")
                    .font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
            ValueRow(title: "预期", value: profileTitle(pending.targetID, version: pending.targetVersion))
            if let result = model.verification {
                if let line = result.active {
                    ValueRow(title: "当前生效", value: profileTitle(line.bundleID, version: line.version))
                    Text(line.maskedIdentity).font(.subheadline).foregroundStyle(.secondary)
                }
                Text("已读取:" + result.checkedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption).foregroundStyle(.secondary)
                if result.outcome != .restartRequired && model.canRestoreStock {
                    NavigationLink { RestoreProfileScreen() } label: {
                        Label("恢复系统默认配置文件", systemImage: "arrow.uturn.backward")
                    }
                }
            }
            if !model.hasPairing || model.verification?.outcome == .wrongDevice {
                Button("恢复连接") { connection = true }
            }
        } footer: {
            Text("确认结果后才能进行新的安装。如果连接变差，请使用可用的恢复系统默认配置文件功能。")
        }
    }
}

struct StepHeading: View {
    let number: String
    let title: String
    let detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label { Text(title) } icon: { Text(number).font(.subheadline.bold()) }
                .font(.title3.bold()).accessibilityLabel("第 \(number) 步。\(title)")
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }.padding(.vertical, 6)
    }
}

private func profileTitle(_ identifier: String, version: String) -> String {
    identifier.replacingOccurrences(of: "com.apple.", with: "") + (version.isEmpty ? "" : " · " + version)
}

struct RestoreProfileScreen: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @ViewState<Bool> private var confirm = false
    var body: some View {
        List {
            Section {
                Text("恢复运营商设置").font(.title2.bold())
                Text("iOS 将为 SIM 选择系统默认配置文件，恢复后需要重启并在「安装」页面验证。")
            }
            Section("所选 SIM") {
                if let line = model.selectedLine {
                    ValueRow(title: "线路", value: line.name + " · " + line.maskedIdentity)
                    ValueRow(title: "当前", value: profileTitle(line.bundleID, version: line.version))
                }
                if let stock = model.stockProfile { ValueRow(title: "系统默认运营商", value: stock.bundleName) }
                else { Text("无法唯一确定默认运营商。无法重置。").foregroundStyle(.secondary) }
            }
            Section {
                if model.receiptUnreadable { Text("上一操作状态不可用。已阻止重置。") }
                else if model.receipt != nil && !model.canRestoreStock {
                    Text("先在对应SIM上完成上一操作并检查连接。")
                }
                if !model.catalog.isDownloaded {
                    Button(model.downloadCanResume ? "继续下载" : "下载安装包 · 170 MB", action: model.downloadCatalog).disabled(model.busy)
                }
                Button("恢复系统默认配置文件", role: .destructive) { confirm = true }
                    .disabled(!model.canRestoreStock)
            } footer: { Text("请开启LocalDevVPN。重置仅影响指定SIM。") }
            CatalogDownloadSection()
            if model.busy && model.downloadProgress == nil { ProgressView(model.status) }
            if !model.downloadRetryAvailable { OperationErrorContent() }
        }.carrierScreen().navigationTitle("恢复配置文件").navigationBarTitleDisplayMode(.inline)
            .alert("恢复系统默认配置文件?", isPresented: $confirm) {
                Button("重置", role: .destructive) { model.restoreStock(); dismiss() }
                Button("取消", role: .cancel) { }
            } message: { Text("\(model.selectedLine?.maskedIdentity ?? "") → \(model.stockProfile?.bundleName ?? "")。连接可能暂时中断。") }
    }
}

struct ServiceCheckGuide: View {
    var body: some View {
        List {
            Section("配置文件是否生效") {
                Text("重启后打开LocalDevVPN，点「验证安装」。应用会将当前安装包与发送到同一SIM的安装包比对。")
                Text("常规安装会比较安装包名称和版本。恢复系统默认配置文件时会验证运营商；版本由 iOS 选择。").foregroundStyle(.secondary)
            }
            Section("移动互联网") {
                Text("关闭 Wi-Fi 和 LocalDevVPN，选择要用于数据的 SIM，并在 Safari 中打开网站。")
            }
            Section("通话") {
                Text("用所选SIM拨打电话，检查双向通话声音。如需VoWiFi，在线路设置中打开「Wi-Fi通话」（如有此项），再测试Wi-Fi通话。")
                Text("应用无法自动确认此 iPhone 上的 VoLTE、VoWiFi 或 EVS 编解码器。").foregroundStyle(.secondary)
            }
            Section("如果通信变差") {
                Text("在「安装」页选择所需SIM，打开「恢复系统默认配置文件」。重置时再次打开Wi-Fi和LocalDevVPN。")
            }
        }.carrierScreen().navigationTitle("检查连接").navigationBarTitleDisplayMode(.inline)
    }
}

/// Lightweight public state, separate from profile verification and tied to visibility.
struct ConnectionStatusSection: View {
    @StateObject private var network = LiveNetworkModel()
    @Environment(\.scenePhase) private var scenePhase
    @ViewState<Bool> private var visible = false
    var body: some View {
        Section {
            if let technology = network.radio.dataTechnology {
                ValueRow(title: "数据线路网络", value: technology)
            }
            ValueRow(title: "网络路由", value: network.route)
        } header: { Text("当前 iPhone") } footer: {
            Text("路由考虑VPN。这不是互联网访问验证。")
        }
        .onAppear { visible = true; network.start() }
        .onDisappear { visible = false; network.stop() }
        .onChange(of: scenePhase) { _, phase in
            guard visible else { return }
            if phase == .active { network.start() } else { network.stop() }
        }
    }
}
