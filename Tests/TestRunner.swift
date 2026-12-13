import Foundation
import CryptoKit

@main
struct TestRunner {
    static var count = 0
    static func check(_ condition: Bool, _ name: String) {
        guard condition else { fatalError("FAIL: \(name)") }
        count += 1
    }
    static func rejects(_ name: String, _ body: () throws -> Void) {
        do { try body(); fatalError("FAIL: \(name) must reject") }
        catch { count += 1 }
    }
    @MainActor
    static func main() async throws {
        try workflowTests()
        try profileToolsTests()
        try await historyMigrationTests(modelURL: URL(fileURLWithPath: CommandLine.arguments[2]).appendingPathComponent("Library.momd"), storeURL: URL(fileURLWithPath: CommandLine.arguments[2]).appendingPathComponent(UUID().uuidString + ".sqlite"))
        await downloadTests(baseURL: URL(string: CommandLine.arguments[3])!)
        diagnosticsTests()
        try await directTelephonyModelTests()
        let imsi = "250011234567890", iccid = "8970101234567890123"
        check(try SIMIdentity.selector(imsi: imsi, iccid: iccid) == imsi + "_ID-" + iccid + "_ID-.bundle", "upstream selector grammar")
        check(SIMIdentity.normalizeICCID(iccid + "F") == iccid, "SIM padding nibble")
        rejects("non-ASCII digits") { _ = try SIMIdentity.selector(imsi: "٢٥٠٠١١٢٣٤٥٦٧٨٩٠", iccid: iccid) }
        rejects("selector path injection") { _ = try SIMIdentity.selector(imsi: "../../carrier", iccid: iccid) }
        rejects("short ICCID") { _ = try SIMIdentity.selector(imsi: imsi, iccid: "1234") }
        check(SIMIdentity.matches(imsi, mcc: "250", mnc: "1"), "MNC zero padding")
        check(!SIMIdentity.matches(imsi, mcc: "", mnc: "1"), "missing MCC")

        let row: [String: Any] = ["Slot": "kOne", "MCC": "250", "MNC": "01", "CFBundleIdentifier": "com.apple.MTS_ru", "CFBundleVersion": "73.0"]
        var values: [String: Any] = ["ProductType": "iPhone16,1", "HardwareModel": "D83AP", "UniqueDeviceID": "test-device",
                                   "ProductVersion": "27.2.1", "BuildVersion": "test", "CarrierBundleInfoArray": [row],
                                   "InternationalMobileSubscriberIdentity": imsi, "IntegratedCircuitCardIdentity": iccid]
        let device = try DeviceSnapshot.parse(values)
        check(device.lines.first?.selector != nil, "slot fallback resolves")
        check(device.lines.first?.maskedIdentity == "SIM •••• 0123", "SIM is masked")
        for version in ["26.0", "26.3", "26.4", "26.6.1", "27.0", "27.2.1"] {
            var versioned = values
            versioned["ProductVersion"] = version
            let parsed = try DeviceSnapshot.parse(versioned)
            check(parsed.version == version && parsed.lines.first?.selector != nil, "SIM parsing on iOS \(version)")
        }
        var second = row; second["Slot"] = "kTwo"
        values["CarrierBundleInfoArray"] = [second]
        values["InternationalMobileSubscriberIdentity2"] = "250019876543210"
        values["IntegratedCircuitCardIdentity2"] = "8970109876543210123"
        check(try DeviceSnapshot.parse(values).lines.first?.selector == nil, "ambiguous eSIM refuses guessing")
        values["InternationalMobileSubscriberIdentity2"] = imsi
        values["IntegratedCircuitCardIdentity2"] = iccid
        values["CarrierBundleInfoArray"] = [row, second]
        check(try DeviceSnapshot.parse(values).lines.allSatisfy { $0.selector == nil }, "duplicate selector disables both lines")
        values["CarrierBundleInfoArray"] = [row, row]
        rejects("duplicate slot IDs") { _ = try DeviceSnapshot.parse(values) }

        let profile = CarrierProfile(path: "test/MTS_ru.bundle", name: "MTS", identifier: "com.apple.MTS_ru", version: "73.0", supported: [], overrides: [["D83", "D84"]])
        check(profile.compatibility(hardware: "d83AP", product: "iPhone16,1") == 400, "case insensitive board matching")
        check(profile.compatibility(hardware: "D93AP", product: "iPhone17,1") == 50, "other board rejected")

        check(!PairingSupport.canCreate(onMajorVersion: 26), "on-device pairing unavailable on iOS 26")
        check(PairingSupport.canCreate(onMajorVersion: 27), "on-device pairing available on iOS 27")
        let key = Curve25519.Signing.PrivateKey()
        var record: [String: Any] = ["identifier": UUID().uuidString, "private_key": key.rawRepresentation,
                                     "public_key": key.publicKey.rawRepresentation, "alt_irk": Data(repeating: 1, count: 16)]
        func encodeRecord() throws -> Data { try PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0) }
        try PairingRecord.validate(encodeRecord())
        count += 1
        record["public_key"] = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
        rejects("mismatched pairing keys") { try PairingRecord.validate(encodeRecord()) }
        record["public_key"] = key.publicKey.rawRepresentation
        record["alt_irk"] = Data(repeating: 1, count: 15)
        rejects("truncated device identity key") { try PairingRecord.validate(encodeRecord()) }
        record["alt_irk"] = nil; record["identifier"] = " "
        rejects("empty pairing identifier") { try PairingRecord.validate(encodeRecord()) }
        rejects("legacy lockdown file") {
            try PairingRecord.validate(PropertyListSerialization.data(fromPropertyList: ["HostID": "legacy"], format: .xml, options: 0))
        }
        let cancelled = PairingSession()
        var interruptCount = 0
        let token = try cancelled.registerInterrupt { interruptCount += 1 }
        check(cancelled.cancel(), "first cancellation wins")
        check(!cancelled.cancel() && interruptCount == 1, "cancellation is idempotent")
        var saved = false
        rejects("cancelled pairing cannot replace keys") { try cancelled.commit { saved = true } }
        check(!saved, "old credentials untouched after cancellation")
        cancelled.unregisterInterrupt(token)
        rejects("no socket registered after cancellation") { _ = try cancelled.registerInterrupt {} }
        let committed = PairingSession()
        try committed.commit { saved = true }
        check(saved && !committed.cancel(), "late cancellation does not undo committed keys")
        rejects("keys saved once") { try committed.commit {} }
        let failedSave = PairingSession()
        rejects("storage error propagated") { try failedSave.commit { throw CarrierError.message("test failure") } }
        check(failedSave.cancel(), "failed save never marks the operation committed")

        let resourceRoot = URL(fileURLWithPath: CommandLine.arguments[1])
        let profiles = try JSONDecoder().decode([CarrierProfile].self, from: Data(contentsOf: resourceRoot.appendingPathComponent("profiles.json")))
        check(profiles.count == 4, "slim catalog has China Telecom cn/mo only")
        check(Set(profiles.map(\.identifier)) == ["com.apple.ChinaTelecom_USIM_cn", "com.apple.ChinaTelecom_USIM_mo"], "slim catalog identifiers")
        check(Set(profiles.map(\.id)).count == profiles.count, "unique package paths")
        let research = try ProfileResearch(directory: resourceRoot)
        check(research.capabilities.count == profiles.count && profiles.allSatisfy { research.capabilities[$0.path] != nil }, "every catalog variant has its own description")
        check(research.document.rules.isEmpty && research.document.sources.isEmpty, "no research recommendations in slim variant")
        let macau = profiles.first { $0.identifier == "com.apple.ChinaTelecom_USIM_mo" && $0.path.hasPrefix("ios2721-v53/") }!
        check(macau.name.contains("独立5G开关"), "Macau profile labelled as SA switch")
        check(ProfileSearch.matches(macau, query: "独立5G", research: research), "search SA switch label")
        check(ProfileSearch.matches(macau, query: "   ", research: research), "empty normalized query")

        let native = try JSONDecoder().decode(NativeCatalog.self, from: Data(contentsOf: resourceRoot.appendingPathComponent("native-profiles.json")))
        check(native.families.count == 1 && native.families[0].products.contains("iPhone18,2"), "slim native family is iPhone 17 Pro family")
        let ctLine = SIMLine(id: "kOne", name: "China Telecom", imsi: "460111234567890", iccid: "8986011234567890123",
            bundleID: "com.apple.ChinaTelecom_USIM_mo", version: "73.0", mcc: "460", mnc: "11")
        let ctDevice = DeviceSnapshot(product: "iPhone18,2", hardware: "V57AP", version: "27.2.1", build: "test", udid: "ct-device", lines: [ctLine])
        check(native.profile(for: ctLine, device: ctDevice, profiles: profiles)?.identifier == "com.apple.ChinaTelecom_USIM_cn",
              "stock resolved from SIM network, not installed Macau donor")
        var noNetwork = ctLine; noNetwork.mcc = ""
        check(native.profile(for: noNetwork, device: ctDevice, profiles: profiles) == nil, "missing network refuses stock guess")
        let ambiguous = NativeCatalog(families: native.families, supportedSIMs: Dictionary(uniqueKeysWithValues: profiles.map { ($0.path, ["46011"]) }))
        check(ambiguous.profile(for: ctLine, device: ctDevice, profiles: profiles) == nil, "ambiguous stock mapping refuses reset")
        for format in [PropertyListSerialization.PropertyListFormat.xml, .binary] {
            let carrierData = try PropertyListSerialization.data(fromPropertyList: ["SupportedSIMs": ["46011"], "Untouched": ["flag": true]], format: format, options: 0)
            let infoData = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.apple.ChinaTelecom_USIM_cn"], format: .binary, options: 0)
            let files: [(String, Data)] = [("Info.plist", infoData), ("carrier.plist", carrierData), ("signatures/common.plist", Data([1, 2, 3]))]
            let reset = try StockReset.files(from: files, expectedIdentifier: "com.apple.ChinaTelecom_USIM_cn")
            let modified = try PropertyListSerialization.propertyList(from: reset[1].1, format: nil) as! [String: Any]
            check((modified["SupportedSIMs"] as? [String]) == [], "reset empties SupportedSIMs")
            check((modified["Untouched"] as? [String: Bool]) == ["flag": true] && reset[0].1 == infoData && reset[2].1 == files[2].1, "reset preserves other settings and bytes")
            rejects("wrong reset donor identity") { _ = try StockReset.files(from: files, expectedIdentifier: "com.apple.ChinaTelecom_USIM_mo") }
        }
        let mtsLine = device.lines[0]
        let restore = InstallReceipt(deviceHash: InstallReceipt.hash(device.udid), selectorHash: InstallReceipt.hash(mtsLine.selector!), targetID: "com.apple.MTS_ru", targetVersion: "", previousID: "com.apple.Vodafone_ro", previousVersion: "73.0", date: Date(), operation: "restoreStock")
        check(!restore.verified(on: device, restartConfirmed: false), "restore cannot verify before explicit restart confirmation")
        check(restore.verified(on: device, restartConfirmed: true), "stock version chosen by OS, not donor version")
        let foreignDevice = DeviceSnapshot(product: device.product, hardware: device.hardware, version: device.version, build: device.build, udid: "other-device", lines: device.lines)
        check(!restore.verified(on: foreignDevice, restartConfirmed: true), "restore result bound to device")
        let changedSIM = SIMLine(id: mtsLine.id, name: mtsLine.name, imsi: "250019999999999", iccid: mtsLine.iccid, bundleID: mtsLine.bundleID, version: mtsLine.version)
        let changedSnapshot = DeviceSnapshot(product: device.product, hardware: device.hardware, version: device.version, build: device.build, udid: device.udid, lines: [changedSIM])
        check(!restore.verified(on: changedSnapshot, restartConfirmed: true), "restore result bound to exact SIM")
        let otherCarrier = SIMLine(id: mtsLine.id, name: mtsLine.name, imsi: mtsLine.imsi, iccid: mtsLine.iccid, bundleID: "com.apple.Vodafone_ro", version: "73.0")
        let stillForeign = DeviceSnapshot(product: device.product, hardware: device.hardware, version: device.version, build: device.build, udid: device.udid, lines: [otherCarrier])
        check(!restore.verified(on: stillForeign, restartConfirmed: true), "foreign profile after reboot keeps reset pending")
        let duplicated = DeviceSnapshot(product: device.product, hardware: device.hardware, version: device.version, build: device.build, udid: device.udid, lines: [mtsLine, mtsLine])
        check(!restore.verified(on: duplicated, restartConfirmed: true), "ambiguous receipt verification rejected")
        let oldReceipt = InstallReceipt(deviceHash: restore.deviceHash, selectorHash: restore.selectorHash, targetID: mtsLine.bundleID, targetVersion: mtsLine.version, previousID: "old", previousVersion: "1", date: Date())
        let decoded = try JSONDecoder().decode(InstallReceipt.self, from: JSONEncoder().encode(oldReceipt))
        check(!decoded.isRestore && decoded.verified(on: device, restartConfirmed: true), "old installation receipts remain readable")
        check(!decoded.verified(on: device, restartConfirmed: false), "refresh cannot silently finish installation before restart confirmation")
        check(!decoded.verified(on: foreignDevice, restartConfirmed: true), "installation confirmation belongs to exact device")
        check(!decoded.verified(on: changedSnapshot, restartConfirmed: true), "installation confirmation belongs to exact SIM")
        check(!decoded.verified(on: stillForeign, restartConfirmed: true), "wrong active profile keeps installation pending")

        let apn = try JSONDecoder().decode([APNEntry].self, from: Data(contentsOf: resourceRoot.appendingPathComponent("apn.json")))
        check(apn.count == 1 && apn[0].country == "中国", "slim APN guide only")

        let testRoot = URL(fileURLWithPath: CommandLine.arguments[2])
        let storeURL = testRoot.appendingPathComponent(UUID().uuidString + ".sqlite")
        let modelURL = testRoot.appendingPathComponent("Library.momd")
        let library = LibraryStore(modelURL: modelURL, storeURL: storeURL)
        try await waitForStore(library)
        library.toggle(profile)
        check(library.favorites.contains(profile.identifier), "favorite saved")
        library.record(OperationEvent(title: "Test profile", detail: "Verified", date: Date()))
        check(library.history.count == 1, "operation saved")
        let reopened = LibraryStore(modelURL: modelURL, storeURL: storeURL)
        try await waitForStore(reopened)
        check(reopened.favorites.contains(profile.identifier), "favorite survives store reopen")
        check(reopened.history.first?.detail == "Verified", "history survives store reopen")
        reopened.toggle(profile)
        check(reopened.favorites.isEmpty, "favorite deletion persists")
        check(reopened.errorMessage == nil, "Core Data operations completed without error")
        print("PASS: \(count) checks (SIM identity, compatibility, pairing validation/cancellation, CommCenter diagnostics, profile research, catalog, Core Data persistence)")
    }
    @MainActor
    static func waitForStore(_ library: LibraryStore) async throws {
        for _ in 0..<100 {
            if library.ready { return }
            if let error = library.errorMessage { throw CarrierError.message(error) }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        throw CarrierError.message("Store loading timeout")
    }
}
