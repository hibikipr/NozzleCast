import CoreSpotlight
import SwiftUI

@main
struct MyApp: App {
    // `appDelegate.store` (not a separate `@State` here) so the same `AppStore` instance the
    // AppDelegate created before this Scene existed is the one the UI reads from — see
    // `AppDelegate.store`'s doc comment for why a second, independently-created instance here
    // would leave a headless-background-launched store unreachable from the UI, and vice versa.
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appDelegate.store)
                // Live Activity tap target — see `PrintActivityWidget`'s `.widgetURL` and
                // `AppStore.handleDeepLink`. Scheme registered in Info.plist's CFBundleURLTypes.
                .onOpenURL { url in
                    guard url.scheme == "nozzlecast",
                          let itemID = url.pathComponents.dropFirst().first,
                          !itemID.isEmpty,
                          itemID != "/"
                    else { return }
                    switch url.host {
                    case "printer":
                        appDelegate.store.handleDeepLink(printerNormalizedID: itemID)
                    case "camera":
                        appDelegate.store.handleDeepLink(cameraPrinterNormalizedID: itemID)
                    case "spool":
                        appDelegate.store.openSpool(id: itemID)
                    default:
                        break
                    }
                }
                .onContinueUserActivity(CSSearchableItemActionType) { activity in
                    appDelegate.store.handleUserActivity(activity)
                }
                .onContinueUserActivity("com.victormanuel.NozzleCast.viewPrinter") { activity in
                    appDelegate.store.handleUserActivity(activity)
                }
                .onContinueUserActivity("com.victormanuel.NozzleCast.viewSpool") { activity in
                    appDelegate.store.handleUserActivity(activity)
                }
        }
    }
}
