import AbleCredit
import SwiftUI
import UIKit

@main
struct AbleCreditSampleApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        registerWrapperUploadToasts()
        return true
    }

    /// Uploads run in a background URLSession; iOS relaunches the app to deliver their results.
    func application(_ application: UIApplication,
                     handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        if !AbleCreditCore.shared.handleBackgroundURLSessionEvents(identifier: identifier,
                                                                   completionHandler: completionHandler) {
            completionHandler()
        }
    }

    /// App-wide upload toasts, shown only when "Wrapper result toasts" is on in Settings.
    private func registerWrapperUploadToasts() {
        Task { @MainActor in
            for await event in AbleCreditCore.shared.uploadEvents() {
                guard WrapperSettings.wrapperToastsEnabled, case .status(let status, let message) = event.kind else { continue }
                let kind = event.fileType == "audio" ? "Audio" : "Photo"
                if status == .uploaded {
                    Toast.show("\(kind) uploaded")
                } else if status == .failed {
                    let detail = (message ?? "").trimmingCharacters(in: .whitespaces)
                    Toast.show(detail.isEmpty ? "\(kind) upload failed" : "\(kind) upload failed: \(detail)", long: true)
                }
            }
        }
    }
}

struct RootView: View {
    var body: some View {
        RouterView()
            .overlayHost()
            .preferredColorScheme(.light)
            .onAppear {
                if Router.shared.stack.isEmpty { Router.shared.reset(ConfigureSdkView()) }
            }
    }
}
