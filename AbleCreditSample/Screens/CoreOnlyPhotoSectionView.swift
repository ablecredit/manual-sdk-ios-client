import AbleCredit
import SwiftUI
import UIKit

/// One photo in `CoreOnlyPhotoSectionActivity`.
struct PhotoRow: Identifiable {
    let id = UUID()
    var fileURL: URL?
    let tag: String
    var status: String
    var requestId: String?
    var serverOnly = false
    var thumbnail: UIImage?

    var isPending: Bool { status == "Captured" || status.hasPrefix("Failed") }
    var isBusy: Bool { ["Saving…", "Processing…", "Queued"].contains(status) || status.hasPrefix("Uploading") }
    var isUploaded: Bool { status.hasPrefix("Uploaded") || serverOnly }
}

@MainActor
final class CorePhotoModel: ObservableObject {
    let applicationId: String
    let sectionName: String
    @Published var title: String
    @Published var tags: [String]?
    @Published var rows: [PhotoRow] = []
    @Published var cameraTag: String?
    private var listeners: [UUID: PhotoRelay] = [:]
    private var started = false

    init(applicationId: String, reference: String, sectionName: String) {
        self.applicationId = applicationId
        self.sectionName = sectionName
        title = reference.isEmpty ? applicationId : reference
    }

    var pendingCount: Int { rows.filter(\.isPending).count }

    var statusLine: String {
        guard !rows.isEmpty else { return "No photos added yet" }
        let uploaded = rows.filter(\.isUploaded).count, pending = pendingCount
        return "\(rows.count) photo(s) added — \(uploaded) uploaded, \(pending) pending, \(rows.count - uploaded - pending) in progress"
    }

    func appear() {
        guard !started else { return }
        started = true
        Task {
            do {
                let forms = try await AbleCreditCore.shared.getPhotoForms(caseApplicationId: applicationId, forceRefresh: false)
                let form = forms.first { $0.name == sectionName && !$0.fields.isEmpty }
                title = formatLabel(sectionName)
                tags = form?.fields.map(\.name) ?? []
            } catch {
                tags = []
                Toast.show("Failed to load section tags: " + error.readable, long: true)
            }
        }
        Task {
            guard let infos = try? await AbleCreditCore.shared.getPhotos(caseApplicationId: applicationId) else { return }
            rows = infos.filter { $0.sectionName == sectionName && $0.tag != nil }.map { info in
                let status: String
                if info.isServerOnly {
                    status = "Saved on server · Tap to download"
                } else {
                    switch info.status {
                    case .uploaded: status = "Uploaded ✓"
                    case .uploading: status = "Uploading…"
                    case .failed: status = "Failed: previous attempt failed"
                    default: status = "Captured"
                    }
                }
                return PhotoRow(fileURL: info.fileURL, tag: info.tag ?? "", status: status, requestId: info.uniqueId,
                                serverOnly: info.isServerOnly, thumbnail: Self.thumbnail(info.fileURL))
            }
        }
    }

    // MARK: Capture

    func capture(tag: String) {
        guard let problem = AbleCreditCore.shared.checkCameraCapturePermissions() else {
            cameraTag = tag
            return
        }
        if problem.locationServicesDisabled {
            Overlays.shared.alert(title: "Location is turned off", message: "Location services must be enabled to continue.",
                                  positive: .init("Enable") { PermissionRequester.openSettings() }, negative: .init("Cancel"))
            return
        }
        Task {
            let granted = await PermissionRequester.request(problem.missingPermissions)
            if granted, AbleCreditCore.shared.checkCameraCapturePermissions() == nil {
                cameraTag = tag
            } else {
                Toast.show(PermissionText.denied(PermissionText.names(problem)), long: true)
            }
        }
    }

    func captured(_ image: UIImage, tag: String) {
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = directory.appendingPathComponent("core_only_\(sectionName)_\(CaseItem.now()).jpg")
        guard let data = image.jpegData(compressionQuality: 0.95), (try? data.write(to: url)) != nil else {
            Toast.show("Photo capture cancelled")
            return
        }
        // Saved with the SDK straight away, without uploading, so it is still listed after leaving
        // the screen. A case holds one photo per tag, so a retake replaces the earlier row.
        if rows.contains(where: { $0.tag == tag && $0.isBusy }) {
            Toast.show("A photo for this tag is still being processed — try again once it finishes", long: true)
            return
        }
        rows.removeAll { $0.tag == tag }
        let row = PhotoRow(fileURL: url, tag: tag, status: "Captured", thumbnail: Self.thumbnail(url))
        rows.append(row)
        process(row, uploadNow: false)
    }

    // MARK: Process

    func processPending() {
        let pending = rows.filter(\.isPending)
        guard !pending.isEmpty else { Toast.show("No pending photos to process"); return }
        pending.forEach { process($0) }
    }

    /// `uploadNow` false only saves the photo, leaving it pending.
    func process(_ row: PhotoRow, uploadNow: Bool = true) {
        guard let file = row.fileURL else { return }
        // A saved photo is already compressed and location-stamped; doing it again would degrade
        // the image and replace the capture location with the current one.
        let saved = row.requestId != nil
        update(row.id) { $0.status = uploadNow ? "Processing…" : "Saving…" }
        let relay = PhotoRelay(model: self, rowId: row.id, uploadNow: uploadNow)
        listeners[row.id] = relay
        let request = AbleCreditPhotoRequest(
            applicationId: applicationId, sectionName: sectionName, tag: row.tag, photo: file,
            location: .init(latitude: nil, longitude: nil, source: .sdk),
            compression: .init(preset: saved ? .none : .medium, quality: 85),
            metadata: .init(embedLocationInExif: !saved),
            upload: .init(uploadImmediately: uploadNow, retryCount: 3))
        AbleCreditCore.shared.processPhoto(request, listener: relay)
    }

    func queued(_ rowId: UUID, requestId: String, uploading: Bool) {
        update(rowId) { $0.requestId = requestId; $0.status = uploading ? "Queued" : "Captured" }
        if !uploading { listeners[rowId] = nil }
    }
    func started(_ rowId: UUID) { update(rowId) { $0.status = "Uploading…" } }
    func progress(_ rowId: UUID, _ value: Int) { update(rowId) { $0.status = "Uploading… \(value)%" } }

    func completed(_ rowId: UUID, serverFileId: String) {
        update(rowId) { $0.status = "Uploaded ✓  id=\(serverFileId)" }
        listeners[rowId] = nil
    }

    func failed(_ rowId: UUID, _ error: AbleCreditPhotoError, uploadNow: Bool) {
        listeners[rowId] = nil
        switch error.code {
        case .locationDisabled:
            update(rowId) { $0.status = "Captured" }
            Overlays.shared.alert(title: "Location is turned off", message: "Location services must be enabled to continue.",
                                  positive: .init("Enable") { PermissionRequester.openSettings() }, negative: .init("Cancel"))
        case .locationPermissionDenied:
            update(rowId) { $0.status = "Captured" }
            Task {
                await PermissionRequester.requestLocation()
                if let row = rows.first(where: { $0.id == rowId }), AbleCreditCore.shared.checkCameraCapturePermissions() == nil {
                    process(row, uploadNow: uploadNow)
                }
            }
        default:
            update(rowId) { $0.status = "Failed: \(error.message)" }
        }
    }

    // MARK: Download

    func download(_ row: PhotoRow) {
        guard let id = row.requestId, row.status != "Downloading…" else { return }
        update(row.id) { $0.status = "Downloading…" }
        Task {
            do {
                let remote = try await AbleCreditCore.shared.getPhotoDownloadUrl(caseApplicationId: applicationId, uniqueId: id)
                let (temp, _) = try await URLSession.shared.download(from: remote)
                let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("server_photo_\(id).jpg")
                try? FileManager.default.removeItem(at: cache)
                try FileManager.default.moveItem(at: temp, to: cache)
                update(row.id) {
                    $0.serverOnly = false
                    $0.fileURL = cache
                    $0.thumbnail = Self.thumbnail(cache)
                    $0.status = "Uploaded ✓"
                }
            } catch {
                Toast.show("Could not download photo: " + error.readable, long: true)
                update(row.id) { $0.status = "Download failed: " + error.readable }
            }
        }
    }

    private func update(_ id: UUID, _ change: (inout PhotoRow) -> Void) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        change(&rows[index])
    }

    /// Quarter-size thumbnail.
    static func thumbnail(_ url: URL?) -> UIImage? {
        guard let url, let image = UIImage(contentsOfFile: url.path) else { return nil }
        let size = CGSize(width: image.size.width / 4, height: image.size.height / 4)
        return UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }
}

private final class PhotoRelay: AbleCreditPhotoListener {
    weak var model: CorePhotoModel?
    let rowId: UUID
    let uploadNow: Bool
    init(model: CorePhotoModel, rowId: UUID, uploadNow: Bool) { self.model = model; self.rowId = rowId; self.uploadNow = uploadNow }

    func onQueued(requestId: String) { Task { @MainActor in model?.queued(rowId, requestId: requestId, uploading: uploadNow) } }
    func onStarted(requestId: String) { Task { @MainActor in model?.started(rowId) } }
    func onProgress(requestId: String, progress: Int) { Task { @MainActor in model?.progress(rowId, progress) } }
    func onCompleted(requestId: String, response: AbleCreditUploadResponse) {
        Task { @MainActor in model?.completed(rowId, serverFileId: response.serverFileId) }
    }
    func onFailed(requestId: String?, error: AbleCreditPhotoError) { Task { @MainActor in model?.failed(rowId, error, uploadNow: uploadNow) } }
}

/// `CoreOnlyPhotoSectionActivity`: tag buttons, system camera, process and upload per photo.
struct CoreOnlyPhotoSectionView: View {
    @StateObject private var model: CorePhotoModel

    init(applicationId: String, reference: String, sectionName: String) {
        _model = StateObject(wrappedValue: CorePhotoModel(applicationId: applicationId, reference: reference, sectionName: sectionName))
    }

    var body: some View {
        VStack(spacing: 0) {
            HeaderBar(title: model.title)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("TAGS").font(.rubik(12, .bold)).kerning(0.72).foregroundColor(AC.muted)
                    VStack(spacing: 10) {
                        if let tags = model.tags {
                            if tags.isEmpty {
                                Text("No tags configured for this section.").font(.rubik(13)).foregroundColor(AC.muted)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            ForEach(tags, id: \.self) { tag in
                                Button("Capture: " + formatLabel(tag)) { model.capture(tag: tag) }
                                    .buttonStyle(FlatButtonStyle(height: 52, fontSize: 15))
                            }
                        }
                    }
                    .padding(.top, 8)
                    Text(model.statusLine).font(.rubik(12)).foregroundColor(AC.muted).padding(.top, 20)
                    Button("Process pending photos", action: model.processPending)
                        .buttonStyle(FlatFilledButtonStyle(height: 40))
                        .disabled(model.pendingCount == 0)
                        .padding(.top, 8)
                    VStack(spacing: 12) {
                        if model.rows.isEmpty {
                            Text("No photos added yet.").font(.rubik(13)).foregroundColor(AC.muted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        ForEach(model.rows) { row in photoCard(row) }
                    }
                    .padding(.top, 16)
                }
                .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 24)
            }
        }
        .background(AC.white.ignoresSafeArea())
        .onAppear(perform: model.appear)
        .fullScreenCover(item: Binding(get: { model.cameraTag.map(CameraRequest.init) }, set: { model.cameraTag = $0?.tag })) { request in
            CameraPicker(onImage: { model.captured($0, tag: request.tag) },
                         onCancel: { Toast.show("Photo capture cancelled") })
                .ignoresSafeArea()
        }
    }

    private func photoCard(_ row: PhotoRow) -> some View {
        let downloading = row.serverOnly && row.status == "Downloading…"
        let spinner = downloading || row.isBusy
        var action: (String, () -> Void)?
        if row.serverOnly && !downloading {
            action = ("Download", { model.download(row) })
        } else if !row.serverOnly && row.isPending {
            action = ("Process", { model.process(row) })
        }

        return VStack(spacing: 0) {
            ZStack {
                AC.gray100
                if let image = row.thumbnail {
                    Image(uiImage: image).resizable().scaledToFill()
                }
                Text(formatLabel(model.sectionName)).font(.rubik(15, .bold)).foregroundColor(AC.white)
                    .multilineTextAlignment(.center).lineLimit(2)
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 24).fill(AC.black.opacity(0.36)))
                    .overlay(RoundedRectangle(cornerRadius: 24).stroke(AC.white.opacity(0.2), lineWidth: 1))
                    .padding(12)
            }
            .frame(height: 180)
            .frame(maxWidth: .infinity)
            .clipped()
            HStack(spacing: 0) {
                Text(formatLabel(row.tag)).font(.rubik(12)).foregroundColor(AC.muted).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(row.status).font(.rubik(11)).foregroundColor(AC.muted).lineLimit(1).padding(.trailing, 6)
                if spinner { Spinner(size: 18).padding(.trailing, 4) }
                if let action {
                    Button(action.0, action: action.1).buttonStyle(TextButtonStyle()).padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
        .background(AC.white)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .card(radius: 20, elevation: 3)
        .contentShape(Rectangle())
        .onTapGesture { if row.serverOnly && !downloading { model.download(row) } }
    }
}

private struct CameraRequest: Identifiable {
    let tag: String
    var id: String { tag }
}
