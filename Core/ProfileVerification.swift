import Foundation

struct ProfileVerification {
    enum Outcome: Equatable {
        case restartRequired, wrongDevice, simMissing, ambiguousSIM, unreadableProfile
        case differentProfile, differentVersion, verified
    }
    let outcome: Outcome
    let active: SIMLine?
    let checkedAt: Date
    var confirmed: Bool { outcome == .verified }
    var title: String {
        switch outcome {
        case .restartRequired: return "重启后需要验证"
        case .wrongDevice: return "已连接另一台iPhone"
        case .simMissing: return "未找到所需 SIM"
        case .ambiguousSIM: return "无法识别SIM"
        case .unreadableProfile: return "未读取到当前配置文件"
        case .differentProfile: return "另一个配置文件已激活"
        case .differentVersion: return "配置文件版本不同"
        case .verified: return "配置文件已确认"
        }
    }
    var guidance: String {
        switch outcome {
        case .restartRequired: return "请重启 iPhone，开启 LocalDevVPN，然后点按“验证安装”。"
        case .wrongDevice: return "请恢复与接收配置文件的 iPhone 的连接。"
        case .simMissing, .ambiguousSIM: return "请在蜂窝设置中启用原SIM并重新读取数据。"
        case .unreadableProfile: return "iOS未返回正确的安装包数据。请重试验证。"
        case .differentProfile: return "预期的安装包未激活。可以重试验证，或在可重置时恢复系统默认配置文件。"
        case .differentVersion: return "运营商安装包相符，但版本与已发送的不同，安装尚未确认。"
        case .verified: return "当前安装包与预期一致。通话和上网需另行测试。"
        }
    }
    init(receipt: InstallReceipt, device: DeviceSnapshot, restartConfirmed: Bool, date: Date = Date()) {
        checkedAt = date
        guard InstallReceipt.hash(device.udid) == receipt.deviceHash else { outcome = .wrongDevice; active = nil; return }
        let lines = device.lines.filter { receipt.matches(device: device, line: $0) }
        guard lines.count == 1, let line = lines.first else {
            outcome = lines.isEmpty ? .simMissing : .ambiguousSIM; active = nil; return
        }
        active = line
        guard restartConfirmed else { outcome = .restartRequired; return }
        guard line.bundleID.hasPrefix("com.apple."), line.version != "0",
              line.version.range(of: "^[0-9]+(\\.[0-9]+)*$", options: .regularExpression) != nil else {
            outcome = .unreadableProfile; return
        }
        guard line.bundleID == receipt.targetID else { outcome = .differentProfile; return }
        outcome = receipt.isRestore || line.version == receipt.targetVersion ? .verified : .differentVersion
    }
}
