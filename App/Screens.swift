import SwiftUI
import UniformTypeIdentifiers

struct ConnectionScreen: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var library: LibraryStore
    @ViewState<Bool> private var importing = false
    @ViewState<String?> private var importError: String? = nil
    private var hasPairing: Bool { model.hasPairing }
    @ViewState<Bool> private var deletingPairing = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack(spacing: 12) {
                            Image(systemName: hasPairing ? "key.fill" : "link")
                                .foregroundStyle(CarrierStyle.accent).font(.title3)
                                .frame(width: 42, height: 42)
                                .background(CarrierStyle.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 13))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(hasPairing ? "准备好连接" : "连接您的 iPhone").font(.headline)
                                Text(hasPairing ? "Remote Pairing已保存" : "一次性创建或导入密钥")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if hasPairing {
                            Button {
                                model.connect()
                            } label: {
                                Label("读取 SIM", systemImage: "arrow.triangle.2.circlepath")
                            }.buttonStyle(CarrierActionStyle()).disabled(model.busy)
                        }
                        if hasPairing {
                            DisclosureGroup("连接设置") { pairingButtons }
                        } else { pairingButtons }
                        AutomaticPairingView(coordinator: model.pairing)
                        Divider()
                        if model.busy { ProgressView(model.status).font(.subheadline) }
                        else { Label(model.status, systemImage: "info.circle").font(.footnote).foregroundStyle(.secondary) }
                        OperationErrorContent()
                    }.padding(.vertical, 6)
                } header: {
                    Text("连接")
                } footer: {
                    Text("连接需打开Wi-Fi和LocalDevVPN。")
                }
                if let device = model.device {
                    Section("设备") {
                        ValueRow(title: "机型", value: device.product)
                        ValueRow(title: "iOS", value: device.version)
                        ValueRow(title: "已读取 SIM", value: String(device.lines.count))
                    }
                }
                ConnectionStatusSection()
                Section {
                    NavigationLink { SetupGuide() } label: { Label("如何准备 iPhone", systemImage: "list.number") }
                    if hasPairing {
                        Button("从此应用删除 pairing", role: .destructive) { deletingPairing = true }
                            .disabled(model.busy || model.receipt != nil)
                    }
                }
                if let error = library.errorMessage { Section { Text(error).font(.footnote).foregroundStyle(.red) } }
            }
            .carrierScreen()
            .navigationTitle("连接")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
                do {
                    guard let url = try result.get().first else { return }
                    let accessible = url.startAccessingSecurityScopedResource()
                    defer { if accessible { url.stopAccessingSecurityScopedResource() } }
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard size <= 2_000_000 else { throw CarrierError.message("Pairing 文件过大。") }
                    try PairingStore.save(Data(contentsOf: url))
                    model.pairingChanged()
                } catch { importError = error.localizedDescription }
            }
            .alert("Pairing文件", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
                Button("知道了", role: .cancel) { importError = nil }
            } message: { Text(importError ?? "") }
            .alert("删除 pairing?", isPresented: $deletingPairing) {
                Button("删除", role: .destructive) {
                    do { try PairingStore.delete(); model.pairingChanged() }
                    catch { importError = error.localizedDescription }
                }
                Button("取消", role: .cancel) { }
            } message: { Text("下次连接请重新创建或导入pairing。") }
        }
    }
    @ViewBuilder private var pairingButtons: some View {
        if PairingSupport.canCreate(onMajorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion) {
            Button(action: model.startAutomaticPairing) {
                Label(hasPairing ? "创建新pairing" : "在iPhone上创建pairing", systemImage: "link.badge.plus")
            }.buttonStyle(CarrierActionStyle(prominent: !hasPairing))
                .disabled(model.busy || model.receiptUnreadable)
        } else if !hasPairing {
            Text("在iOS 26上从电脑导入pairing文件。").font(.footnote).foregroundStyle(.secondary)
        }
        Button { importing = true } label: {
            Label(hasPairing ? "替换 pairing 文件" : "从文件导入", systemImage: "square.and.arrow.down")
        }.buttonStyle(CarrierActionStyle(prominent: !hasPairing && !PairingSupport.canCreate(onMajorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion)))
            .disabled(model.busy || model.receipt != nil)
    }

}

struct AutomaticPairingView: View {
    @ObservedObject var coordinator: PairingCoordinator
    var body: some View {
        if coordinator.running {
            VStack(alignment: .leading, spacing: 12) {
                ProgressView(coordinator.phase).font(.subheadline)
                Text("在设置 → 隐私与安全性 → 开发者模式中选择“\(coordinator.hostName)”。在系统弹窗中确认代码。")
                    .font(.footnote).foregroundStyle(.secondary)
                if let pin = coordinator.pin {
                    Text(pin).font(.system(.largeTitle, design: .monospaced).bold()).tracking(6)
                        .accessibilityLabel("配对代码:" + pin.map(String.init).joined(separator: " "))
                    Button("复制代码") {
                        UIPasteboard.general.setItems([["public.utf8-plain-text": pin]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                    }
                    Text("代码也会显示在系统后台任务卡片中，若没有卡片，请返回此处复制代码并在设置中输入。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let notice = coordinator.backgroundNotice { Text(notice).font(.footnote).foregroundStyle(.orange) }
                Button("取消配对", role: .cancel) { coordinator.cancel() }
            }.padding(.vertical, 8)
        }
    }
}

struct ProfilesScreen: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var library: LibraryStore
    @ViewState<[CarrierProfile]> private var available: [CarrierProfile] = []
    var body: some View {
        List {
            Section {
                Text("中国电信：选澳门版开启独立5G开关，大陆版为系统默认。打开后点「选择安装」。")
                    .font(.subheadline).foregroundStyle(.secondary)
                if let line = model.selectedLine {
                    Label("用于 \(line.name) · \(line.maskedIdentity)", systemImage: "simcard").font(.subheadline)
                }
            }
            Section("\(available.count) 个配置文件") {
                ForEach(available) { profile in
                    NavigationLink { ProfileDetail(profile: profile) } label: {
                        ProfileCatalogRow(profile: profile, operators: nil, favorite: false)
                    }
                }
                if available.isEmpty {
                    ContentUnavailableView("未找到配置文件", systemImage: "line.3.horizontal.decrease.circle",
                        description: Text("先连接 iPhone 读取 SIM，再回来选择。"))
                }
            }
        }
        .carrierScreen()
        .navigationTitle("配置文件")
        .navigationBarTitleDisplayMode(.inline)
        .task { refresh() }
        .onReceive(model.$device) { _ in DispatchQueue.main.async { refresh() } }
    }
    private func refresh() { available = model.catalog.available(for: model.device) }
}

struct ProfileDetail: View {
    let profile: CarrierProfile
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var library: LibraryStore
    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(profile.regionLabel).font(.system(.title, design: .monospaced, weight: .bold))
                            .foregroundStyle(CarrierStyle.accent).frame(width: 68, height: 68)
                            .background(CarrierStyle.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 22))
                        Spacer()
                        Text("v" + profile.version).font(.caption.monospaced().weight(.semibold))
                            .padding(10).background(CarrierStyle.accent.opacity(0.07), in: Capsule())
                    }
                    Text(profile.displayName).font(.system(.largeTitle, design: .rounded, weight: .bold))
                    Text(profile.bundleName).font(.subheadline).foregroundStyle(.secondary)
                }.padding(.vertical, 12)
                LabeledContent("版本", value: profile.version)
            }
            if let error = library.errorMessage { Section { Text(error).foregroundStyle(.red) } }
        }
        .carrierScreen()
        .navigationTitle("配置文件").navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                Button {
                    if model.receipt != nil { model.showInstallation() }
                    else { model.choose(profile) }
                } label: {
                    Label(model.receipt == nil ? "选择安装" : "转到当前安装", systemImage: "arrow.right")
                }.buttonStyle(CarrierActionStyle()).disabled(model.busy)
                Text("SIM 与确认 — 在下一屏").font(.caption).foregroundStyle(.secondary)
            }.padding().background(.regularMaterial)
        }
    }
}

struct HistoryScreen: View {
    @EnvironmentObject private var library: LibraryStore
    var body: some View {
        List {
            Section {
                Picker("SIM", selection: Binding(get: { library.historyFilter ?? "all" }, set: { library.filterHistory($0 == "all" ? nil : $0) })) {
                    Text("全部 SIM").tag("all")
                    ForEach(Array(library.historySIMs.enumerated()), id: \.element.id) { index, sim in
                        Text("\(sim.label) · \(index + 1)").tag(sim.id)
                    }
                    Text("不绑定SIM").tag("legacy")
                }
            }
            if let error = library.errorMessage { Text(error).foregroundStyle(.red) }
            if library.history.isEmpty { ContentUnavailableView("暂无操作", systemImage: "clock", description: Text("当前筛选条件下无记录。")) }
            ForEach(library.history) { event in
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(event.title).font(.headline)
                        Text(event.detail).font(.subheadline)
                        Text(event.date, format: .dateTime.day().month().year().hour().minute()).font(.caption).foregroundStyle(.secondary)
                    }
                    if let context = event.context {
                        Text(context.simLabel).font(.subheadline).foregroundStyle(.secondary)
                        ValueRow(title: "之前", value: package(context.previousID, context.previousVersion))
                        ValueRow(title: "目标", value: package(context.targetID, context.targetVersion))
                        if let active = context.activeID { ValueRow(title: "正在验证", value: package(active, context.activeVersion ?? "")) }
                    }
                }
            }
        }.carrierScreen().navigationTitle("历史").toolbar(.visible, for: .navigationBar)
    }
    private func package(_ id: String, _ version: String) -> String {
        id.replacingOccurrences(of: "com.apple.", with: "") + (version.isEmpty ? "· 版本由 iOS 选择" : " · " + version)
    }
}

struct GuideScreen: View {
    @EnvironmentObject private var model: AppModel
    @ViewState<String> private var query = ""
    private let entries: [APNEntry] = Bundle.main.url(forResource: "apn", withExtension: "json")
        .flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([APNEntry].self, from: $0) } ?? []
    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink { SetupGuide() } label: { Label("准备与连接", systemImage: "link") }
                    NavigationLink { ServiceCheckGuide() } label: { Label("安装后如何检查连接", systemImage: "checklist") }
                    NavigationLink { DiagnosticsScreen(diagnostics: model.diagnostics) } label: { Label("技术报告", systemImage: "doc.text") }
                    NavigationLink { HistoryScreen() } label: { Label("操作记录", systemImage: "clock") }
                    NavigationLink { AboutScreen() } label: { Label("关于与许可", systemImage: "info.circle") }
                }
                ForEach(["俄罗斯", "白俄罗斯"], id: \.self) { country in
                    Section(country) {
                        ForEach(entries.filter { $0.country == country && (query.isEmpty || $0.name.localizedStandardContains(query)) }, id: \.name) { entry in
                            NavigationLink(entry.name) {
                                List {
                                    Section("APN 与 MMS") { Text(entry.details).textSelection(.enabled).font(.body.monospaced()) }
                                    Section("在哪输入") {
                                        Text("设置 → 蜂窝网络 → 所需线路 → 蜂窝数据网络。")
                                        Text("仅当运营商安装包允许手动编辑时，此部分才可用。IMS/VoLTE/Wi-Fi Calling 的值由安装包设定。").foregroundStyle(.secondary)
                                    }
                                    Section { Text("最新设置可向运营商确认。").font(.footnote) }
                                }.carrierScreen().navigationTitle(entry.name)
                            }
                        }
                    }
                }
                CreditsSection()
            }.carrierScreen().navigationTitle("帮助").searchable(text: $query, prompt: "查找运营商")
        }
    }
}

struct SetupGuide: View {
    var body: some View {
        List {
            Section("1 · 准备") {
                Text("本应用支持 iOS 26.0 及更高版本，包括 iOS 27。")
                Text("通过侧载安装CarrierSelector。安装LocalDevVPN并开启Wi-Fi。")
                Text("在iOS 27上开启LocalDevVPN并点按“在iPhone上创建pairing”。在设置 → 隐私与安全性 → 开发者模式中选择CarrierSelector服务并输入应用显示的代码。连接验证后密钥将自动保存。")
                Text("在 iOS 26 上，请在电脑上使用 idevice_pair 或 iLoader 为此 iPhone 创建 Remote Pairing 文件，并保存到“文件”中。然后导入应用。iOS 27 也支持导入。")
                Link("在电脑上获取pairing", destination: URL(string: "https://github.com/jkcoxson/idevice_pair")!)
            }
            Section("2 · 连接") {
                Text("在“安装”标签页导入 Remote Pairing。启用 LocalDevVPN：设备地址 10.7.0.1。允许访问本地网络，然后点按“读取 SIM”。")
                Text("请使用这台iPhone的Remote Pairing。").foregroundStyle(.secondary)
            }
            Section("3 · 安装") {
                Text("在「安装」页选择SIM，点「选择配置文件」。在配置文件库打开配置文件，点「选择安装」。下载安装包，核对所选SIM与配置文件，再点「安装配置文件」。传输时不要关闭应用。")
            }
            Section("4 · 验证") {
                Text("手动重启iPhone。再次打开LocalDevVPN，打开应用并点「验证安装」。")
            }
            Section("恢复配置文件") {
                Text("在「安装」页选择 SIM 并点击「恢复系统默认配置文件」，需要 LocalDevVPN、Remote Pairing 和已下载的配置文件库，发送恢复后重启 iPhone，开启 VPN 并点击「验证安装」。")
                Text("若无法确定 SIM 的系统默认运营商，将无法恢复。")
            }
        }.carrierScreen().navigationTitle("准备").navigationBarTitleDisplayMode(.inline).toolbar(.visible, for: .navigationBar)
    }
}

struct AboutScreen: View {
    var body: some View {
        List {
            Section("CarrierSelector · \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")") {
                Text("通过 LocalDevVPN 选择、安装和验证运营商配置文件。")
            }
            Section("许可证") {
                ForEach(["CarrierSelector", "idevice", "ZIPFoundation", "CarrierSIM"], id: \.self) { name in
                    NavigationLink(name) {
                        ScrollView {
                            Text(Bundle.main.url(forResource: name + "-LICENSE", withExtension: "txt")
                                .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "许可证不可用")
                            .font(.footnote.monospaced()).textSelection(.enabled).padding()
                        }.navigationTitle(name)
                    }
                }
                Text("运营商安装包权利归Apple所有。它们从原项目库单独下载。").font(.footnote)
            }
            CreditsSection()
        }.carrierScreen().navigationTitle("关于")
    }
}
