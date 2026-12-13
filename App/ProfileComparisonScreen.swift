import SwiftUI

struct ProfileComparisonScreen: View {
    let profile: CarrierProfile
    @EnvironmentObject private var model: AppModel
    var body: some View {
        List {
            if let device = model.device, let line = model.selectedLine {
                let comparison = ProfileComparison(current: line, selected: profile, device: device,
                    profiles: model.catalog.profiles, research: model.catalog.research)
                Section {
                    ValueRow(title: "SIM", value: line.maskedIdentity)
                    ValueRow(title: "当前安装包", value: line.bundleID.replacingOccurrences(of: "com.apple.", with: "") + " · " + line.version)
                    ValueRow(title: "已选安装包", value: profile.bundleName + " · " + profile.version)
                } footer: {
                    Text("正在比较配置文件库中适用于此 iPhone 型号的安装包设置，这并非对实际服务的测量。")
                }
                if !comparison.currentFound {
                    Section {
                        Text("目录中没有版本为 \(line.version) 的当前安装包，其设置未知。")
                            .foregroundStyle(.secondary)
                    }
                }
                ComparisonSections(comparison: comparison)
            } else {
                ContentUnavailableView("选择 SIM", systemImage: "simcard", description: Text("连接iPhone并在安装页选择线路。"))
            }
        }.carrierScreen().navigationTitle("比较配置文件").navigationBarTitleDisplayMode(.inline)
    }
}

struct ComparisonSections: View {
    let comparison: ProfileComparison
    var firstLabel = "当前"
    var secondLabel = "已选择"
    var body: some View {
        Section("不同 · \(comparison.changed.count)") {
            if comparison.changed.isEmpty {
                Text(comparison.unknown.isEmpty ? "比较的设置相同。" : "现有数据中无差异。部分设置未能比对。").foregroundStyle(.secondary)
            }
            ForEach(comparison.changed) { ComparisonRow(difference: $0, firstLabel: firstLabel, secondLabel: secondLabel) }
        }
        if !comparison.unknown.isEmpty {
            Section("数据不足 · \(comparison.unknown.count)") {
                ForEach(comparison.unknown) { ComparisonRow(difference: $0, firstLabel: firstLabel, secondLabel: secondLabel) }
            }
        }
        if !comparison.unchanged.isEmpty {
            Section {
                DisclosureGroup("相同 · \(comparison.unchanged.count)") {
                    ForEach(comparison.unchanged) { ComparisonRow(difference: $0, firstLabel: firstLabel, secondLabel: secondLabel) }
                }
            }
        }
    }
}

private struct ComparisonRow: View {
    let difference: ProfileDifference
    let firstLabel: String
    let secondLabel: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(difference.title, systemImage: difference.changed ? "arrow.triangle.2.circlepath" : difference.comparable ? "equal.circle" : "questionmark.circle").font(.headline)
            ValueRow(title: firstLabel, value: difference.current.text)
            ValueRow(title: secondLabel, value: difference.selected.text)
        }.font(.subheadline).padding(.vertical, 6)
    }
}
