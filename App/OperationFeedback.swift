import SwiftUI

struct OperationErrorContent: View {
    @EnvironmentObject private var model: AppModel
    var openConnection: (() -> Void)? = nil
    var body: some View {
        if let error = model.lastError {
            VStack(alignment: .leading, spacing: 12) {
                Label(model.connectionFailure?.title ?? model.status, systemImage: "exclamationmark.circle").font(.headline)
                Text(error).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                if let issue = model.connectionFailure {
                    if issue.needsPairing, let openConnection {
                        Button("连接设置", action: openConnection).disabled(model.busy)
                    } else if !issue.needsPairing {
                        Button("重新连接") { model.connect() }.disabled(model.busy)
                    }
                    if let technical = issue.technical {
                        DisclosureGroup("技术信息") { Text(technical).font(.caption.monospaced()) }
                            .font(.subheadline)
                    }
                }
            }
        }
    }
}

struct CatalogProgressContent: View {
    let progress: DownloadProgress
    let cancel: () -> Void
    private func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch progress.phase {
            case .downloading:
                HStack {
                    Text("下载安装包").font(.headline)
                    Spacer()
                    if let fraction = progress.fraction { Text(fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit() }
                }
                ProgressView(value: progress.fraction).progressViewStyle(.linear)
                    .accessibilityLabel("下载安装包")
                Text(progress.expected.map { "\(bytes(progress.received)) / \(bytes($0))" } ?? "已下载 \(bytes(progress.received))")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button("暂停", action: cancel).buttonStyle(CarrierActionStyle(prominent: false))
            case .validating:
                ProgressView("正在验证安装包…")
                Text("文件已下载，正在验证完整性。").font(.subheadline).foregroundStyle(.secondary)
            case .cancelling:
                ProgressView("正在停止下载…")
            }
        }.padding(.vertical, 4)
    }
}

struct CatalogDownloadSection: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        if let progress = model.downloadProgress {
            Section { CatalogProgressContent(progress: progress, cancel: model.cancelCatalogDownload) }
        } else if model.downloadRetryAvailable {
            Section {
                Text(model.downloadMessage ?? "安装包未下载。").font(.subheadline)
                Button(model.downloadCanResume ? "继续下载" : "重新下载", action: model.downloadCatalog).disabled(model.busy)
                if model.downloadCanResume { Button("从头开始", action: model.restartCatalogDownload).disabled(model.busy) }
            } footer: { Text(model.downloadCanResume ? "若已保存数据不再可用，下载将从头开始。" : "无法继续此次尝试，安装包将重新下载。") }
        }
    }
}
