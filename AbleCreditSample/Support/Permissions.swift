import AVFoundation
import CoreLocation
import UIKit

/// Asks for the permissions the SDK checks. The SDK only checks (and refuses to record or capture
/// without them); asking is the app's job, so the prompts appear at a moment that makes sense.
@MainActor
enum PermissionRequester {
    static func requestMicrophone() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { continuation.resume(returning: $0) }
        }
    }

    static func requestCamera() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .video)
    }

    static func requestLocation() async {
        await LocationAsker.shared.ask()
    }

    /// Asks for each permission the SDK reported missing ("Microphone", "Camera", "Location").
    /// Returns true when all of them are granted afterwards.
    static func request(_ missing: [String]) async -> Bool {
        var granted = true
        for raw in missing {
            let name = raw.lowercased()
            if name.contains("micro") || name.contains("record") {
                granted = await requestMicrophone() && granted
            } else if name.contains("camera") {
                granted = await requestCamera() && granted
            } else if name.contains("location") {
                await requestLocation()
                let status = CLLocationManager().authorizationStatus
                granted = (status == .authorizedWhenInUse || status == .authorizedAlways) && granted
            }
        }
        return granted
    }

    static func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
}

/// Waits for the when-in-use location prompt to be answered.
@MainActor
private final class LocationAsker: NSObject, CLLocationManagerDelegate {
    static let shared = LocationAsker()
    private let manager = CLLocationManager()
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func ask() async {
        guard manager.authorizationStatus == .notDetermined else { return }
        await withCheckedContinuation { continuation in
            waiting.append(continuation)
            manager.delegate = self
            manager.requestWhenInUseAuthorization()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            guard status != .notDetermined else { return }
            self.waiting.forEach { $0.resume() }
            self.waiting = []
        }
    }
}
