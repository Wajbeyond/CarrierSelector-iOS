import Foundation
import CryptoKit

enum PairingRecord {
    static func validate(_ data: Data) throws {
        guard data.count < 2_000_000,
              let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let identifier = plist["identifier"] as? String, !identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let privateKey = plist["private_key"] as? Data, privateKey.count == 32,
              let publicKey = plist["public_key"] as? Data, publicKey.count == 32 else {
            throw CarrierError.message("需要包含 identifier、private_key 和 public_key 的 Remote Pairing。普通 Lockdown pairing 文件不适用。")
        }
        let key = try Curve25519.Signing.PrivateKey(rawRepresentation: privateKey)
        guard key.publicKey.rawRepresentation == publicKey else {
            throw CarrierError.message("pairing公钥与私钥不匹配。")
        }
        if let irk = plist["alt_irk"], (irk as? Data)?.count != 16 {
            throw CarrierError.message("pairing中的设备标识密钥无效。")
        }
    }
}
