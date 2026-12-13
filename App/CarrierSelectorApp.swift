import SwiftUI

// Select the property-wrapper API explicitly; Xcode 27 also exports a State macro.
typealias ViewState<Value> = SwiftUI.State<Value>

@main
struct CarrierSelectorApp: App {
    @UIApplicationDelegateAdaptor(LifecycleDelegate.self) private var lifecycle
    @StateObject private var model = AppModel.shared
    @StateObject private var library = LibraryStore()

    var body: some Scene {
        WindowGroup {
            // Slim single-page variant: installation flow only.
            InstallationScreen().id(model.installationNavigationID)
            .tint(CarrierStyle.accent)
            .environmentObject(model)
            .environmentObject(library)
            .onReceive(model.events) { event in library.record(event) }
        }
    }
}
