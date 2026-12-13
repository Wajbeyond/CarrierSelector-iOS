import SwiftUI

struct ProfileResearchSections: View {
    let profile: CarrierProfile
    @EnvironmentObject private var model: AppModel
    @AppStorage("profiles.russianOperator") private var operatorID = RussianOperator.all.rawValue
    @AppStorage("profiles.operatorAutomatic") private var automaticOperator = true
    private var selectedOperator: RussianOperator { automaticOperator ? model.inferredOperator ?? .all : RussianOperator(rawValue: operatorID) ?? .all }
    private var research: ProfileResearch { model.catalog.research }
    private var notes: [RussiaRule] { research.rules(for: profile, operator: selectedOperator) }
    private var candidate: Bool {
        research.isCandidate(profile, operator: selectedOperator, hardware: model.device?.hardware)
    }

    var body: some View {
        Section {
            forecast("VoLTE", key: \.volte, yes: "默认开启", no: "默认关闭")
            forecast("VoWiFi", key: \.wifiWithoutEntitlement, yes: "未经源运营商确认", no: "需要源运营商确认")
            forecast("EVS", key: \.evs, yes: "设置中有", no: "不在编解码器列表中")
            forecast("5G", key: \.fiveGSwitch, yes: "开关可用", no: "开关已隐藏")
        } header: { Text("安装包中的设置") } footer: {
            Text("这些参数写在配置文件中。VoLTE、VoWiFi和5G还取决于SIM与运营商网络。")
        }
        Section {
            OperatorFilterPicker()
            Label(candidate ? "在俄罗斯精选集" : "不在精选集中",
                  systemImage: candidate ? "checklist" : "info.circle")
                .foregroundStyle(candidate ? CarrierStyle.accent : Color.secondary)
            if notes.isEmpty {
                Text("无此运营商的可用信息。").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(notes) { note in
                VStack(alignment: .leading, spacing: 8) {
                    Text(note.operatorNames).font(.headline)
                    Text(note.summary ?? note.reason)
                    ForEach(note.limitations, id: \.self) { Text($0).foregroundStyle(.secondary) }
                }.font(.subheadline).padding(.vertical, 4)
            }
            ForEach(research.blockers(for: profile, hardware: model.device?.hardware), id: \.self) { blocker in
                Label(blocker, systemImage: "exclamationmark.circle").font(.subheadline).foregroundStyle(.orange)
            }
            if model.device == nil {
                Text("连接iPhone以确认兼容性。").font(.footnote).foregroundStyle(.secondary)
            }
            if model.catalog.researchError != nil { Text("无法加载配置文件说明。").foregroundStyle(.orange) }
        } header: { Text("俄罗斯运营商") }
        Section {
            DisclosureGroup("全部设置") {
                ForEach(research.rows(for: profile, hardware: model.device?.hardware)) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.title).font(.subheadline)
                        Text(row.value).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                if research.rows(for: profile, hardware: model.device?.hardware).isEmpty {
                    Text("无此iPhone型号的数据。").foregroundStyle(.secondary)
                }
            }
        }
    }
    private func forecast(_ title: String, key: KeyPath<ProfileCapabilities, Bool?>, yes: String, no: String) -> some View {
        let settings = research.settings(for: profile, hardware: model.device?.hardware)
        let values = Set(settings.map { $0[keyPath: key] })
        let text = values.count > 1 ? "取决于 iPhone 型号" : values.first.flatMap { $0 }.map { $0 ? yes : no } ?? "未注明"
        return VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.semibold))
            Text(text).font(.subheadline).foregroundStyle(.secondary)
        }
    }
}
