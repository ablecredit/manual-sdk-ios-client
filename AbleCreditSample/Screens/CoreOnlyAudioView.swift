import AbleCredit
import AVFoundation
import SwiftUI

/// One recording in `CoreOnlyAudioActivity`.
struct RecordingRow: Identifiable, Equatable {
    let uniqueId: String
    let displayIndex: Int
    var hasAudio: Bool
    var durationMillis: Int64
    var status: String
    var elapsedMillis: Int64 = 0
    var uploadProgress: Int?
    var id: String { uniqueId }
}

@MainActor
final class CoreAudioModel: ObservableObject {
    let applicationId: String
    @Published var rows: [RecordingRow] = []
    @Published var isRecording = false
    @Published var activeId: String?
    @Published var playingId: String?
    @Published var playbackPosition: Int64 = 0
    @Published var startingClick = false

    private var startedAt: Date?
    private var timer: Timer?
    private var relay: AudioRelay?
    private var serverPlayer: ServerRecordingPlayer?

    init(applicationId: String) { self.applicationId = applicationId }

    var statusLine: String {
        guard !rows.isEmpty else { return "No recordings yet" }
        return "\(rows.count) recording(s) — \(rows.filter { $0.status.hasPrefix("Uploaded") }.count) uploaded"
    }

    func appear() {
        let relay = AudioRelay(self)
        self.relay = relay
        AbleCreditCore.shared.setUploadStatusListener(relay)
        AbleCreditCore.shared.setUploadProgressListener(relay)
        Task {
            if let infos = try? await AbleCreditCore.shared.getRecordings(caseApplicationId: applicationId) {
                rows = infos.filter { $0.status != .inProgress }.enumerated().map { index, info in
                    RecordingRow(uniqueId: info.uniqueId, displayIndex: index + 1, hasAudio: true,
                                 durationMillis: info.durationMillis, status: Self.label(info.status))
                }.reversed()
            }
            reattach()
        }
    }

    func disappear() {
        AbleCreditCore.shared.setUploadStatusListener(nil)
        AbleCreditCore.shared.setUploadProgressListener(nil)
        AbleCreditCore.shared.stopPlayback()
        serverPlayer?.stop()
        stopTimer()
    }

    static func label(_ status: AbleCreditFileStatus) -> String {
        switch status {
        case .uploaded: return "Uploaded ✓"
        case .uploading: return "Uploading…"
        case .failed: return "Failed"
        case .cancelled: return "Cancelled"
        default: return "Captured"
        }
    }

    private func reattach() {
        let core = AbleCreditCore.shared
        guard core.isRecordingInProgress, core.ongoingRecordingApplicationId == applicationId, let relay,
              core.attachToOngoingRecording(caseApplicationId: applicationId, callback: relay),
              let id = core.ongoingRecordingUniqueId else { return }
        isRecording = true
        activeId = id
        if !rows.contains(where: { $0.uniqueId == id }) {
            rows.insert(RecordingRow(uniqueId: id, displayIndex: rows.count + 1, hasAudio: false, durationMillis: 0, status: "Recording…"), at: 0)
        }
        startTimer(from: core.recordingStartedAt(uniqueId: id))
    }

    // MARK: Recording

    func newRecording() {
        guard !isRecording, !startingClick else { return }
        startingClick = true
        guard let problem = AbleCreditCore.shared.checkRecordingCapturePermissions() else {
            begin()
            return
        }
        if problem.locationServicesDisabled {
            Overlays.shared.alert(title: "Location is turned off", message: "Location services must be enabled to continue.",
                                  positive: .init("Enable") { [weak self] in
                                      self?.startingClick = false
                                      PermissionRequester.openSettings()
                                  },
                                  negative: .init("Cancel") { [weak self] in self?.startingClick = false })
            return
        }
        Task {
            let granted = await PermissionRequester.request(problem.missingPermissions)
            startingClick = false
            if granted, AbleCreditCore.shared.checkRecordingCapturePermissions() == nil {
                newRecording()
            } else {
                Toast.show(PermissionText.denied(PermissionText.names(problem)), long: true)
            }
        }
    }

    private func begin() {
        guard let relay else { startingClick = false; return }
        isRecording = true
        startingClick = false
        AbleCreditCore.shared.startRecording(caseApplicationId: applicationId, callback: relay)
    }

    func recordingStarted(_ id: String) {
        activeId = id
        rows.insert(RecordingRow(uniqueId: id, displayIndex: rows.count + 1, hasAudio: false, durationMillis: 0, status: "Recording…"), at: 0)
        startTimer(from: Date())
    }

    func recordingStopped(_ id: String, duration: Int64) {
        isRecording = false
        activeId = nil
        stopTimer()
        update(id) { $0.hasAudio = true; $0.durationMillis = duration; $0.status = "Captured" }
    }

    func recordingFailed(_ message: String) {
        isRecording = false
        activeId = nil
        stopTimer()
        Toast.show("Recording error: \(message)", long: true)
    }

    func stop() { AbleCreditCore.shared.stopRecording() }

    private func startTimer(from start: Date) {
        startedAt = start
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        tick()
    }

    private func tick() {
        guard let activeId, let startedAt else { return }
        update(activeId) { $0.elapsedMillis = Int64(Date().timeIntervalSince(startedAt) * 1000) }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
        startedAt = nil
    }

    // MARK: Upload

    func upload(_ row: RecordingRow) {
        update(row.uniqueId) { $0.status = "Uploading…"; $0.uploadProgress = 0 }
        Task {
            do {
                try await AbleCreditCore.shared.uploadRecording(caseApplicationId: applicationId, uniqueId: row.uniqueId)
            } catch {
                let message = error.readable
                update(row.uniqueId) { $0.status = "Failed: \(message)"; $0.uploadProgress = nil }
                Toast.show("Audio upload failed: " + (message.isEmpty ? "Unknown error" : message), long: true)
            }
        }
    }

    func uploadStatus(_ id: String, fileType: String?, status: AbleCreditFileStatus, message: String?) {
        guard fileType == "audio" else { return }
        update(id) {
            $0.status = Self.label(status)
            if status != .uploading { $0.uploadProgress = nil }
        }
        if status == .failed { Toast.show("Audio upload failed: " + (message ?? "Unknown error"), long: true) }
    }

    func uploadProgress(_ id: String, progress: Int) { update(id) { $0.uploadProgress = progress } }

    // MARK: Playback

    func togglePlay(_ row: RecordingRow) {
        guard !isRecording, let relay else { return }
        if playingId == row.uniqueId {
            AbleCreditCore.shared.stopPlayback()
            serverPlayer?.stop()
            playingId = nil
            return
        }
        serverPlayer?.stop()
        AbleCreditCore.shared.playRecording(uniqueId: row.uniqueId, listener: relay)
    }

    func playbackStarted(_ id: String, duration: Int64) {
        playingId = id
        playbackPosition = 0
        update(id) { if $0.durationMillis == 0 { $0.durationMillis = duration } }
    }

    func playbackProgress(_ id: String, position: Int64) {
        if playingId == id { playbackPosition = position }
    }

    func playbackStopped(_ id: String) {
        if playingId == id { playingId = nil }
    }

    func playbackError(_ id: String, code: Int, message: String) {
        if code == AbleCreditErrorCode.recordingNotDownloaded, let relay {
            Toast.show("Loading recording from server…")
            let player = ServerRecordingPlayer()
            serverPlayer = player
            player.play(applicationId: applicationId, uniqueId: id, listener: relay)
        } else {
            playingId = nil
            Toast.show(message)
        }
    }

    private func update(_ id: String, _ change: (inout RecordingRow) -> Void) {
        guard let index = rows.firstIndex(where: { $0.uniqueId == id }) else { return }
        change(&rows[index])
    }
}

/// Weak bridge from SDK callbacks to the model.
private final class AudioRelay: AbleCreditRecordingCallback, AbleCreditPlaybackListener,
    AbleCreditUploadStatusListener, AbleCreditUploadProgressListener {
    weak var model: CoreAudioModel?
    init(_ model: CoreAudioModel) { self.model = model }

    func onRecordingStarted(uniqueId: String) { Task { @MainActor in model?.recordingStarted(uniqueId) } }
    func onRecordingStopped(uniqueId: String, durationMillis: Int64) {
        Task { @MainActor in model?.recordingStopped(uniqueId, duration: durationMillis) }
    }
    func onError(message: String, errorCode: Int) { Task { @MainActor in model?.recordingFailed(message) } }

    func onPlaybackStarted(uniqueId: String, durationMillis: Int64) {
        Task { @MainActor in model?.playbackStarted(uniqueId, duration: durationMillis) }
    }
    func onPlaybackProgress(uniqueId: String, positionMillis: Int64, durationMillis: Int64) {
        Task { @MainActor in model?.playbackProgress(uniqueId, position: positionMillis) }
    }
    func onPlaybackStopped(uniqueId: String) { Task { @MainActor in model?.playbackStopped(uniqueId) } }
    func onError(uniqueId: String, errorCode: Int, message: String) {
        Task { @MainActor in model?.playbackError(uniqueId, code: errorCode, message: message) }
    }

    func onUploadStatusChanged(applicationId: String?, sectionName: String?, fileType: String?,
                               uniqueId: String, status: AbleCreditFileStatus, message: String?) {
        Task { @MainActor in model?.uploadStatus(uniqueId, fileType: fileType, status: status, message: message) }
    }
    func onUploadProgress(uniqueId: String, progress: Int) {
        Task { @MainActor in model?.uploadProgress(uniqueId, progress: progress) }
    }
}

/// `ServerRecordingPlayer`: streams a server-only recording from its download URL.
@MainActor
final class ServerRecordingPlayer {
    private var player: AVPlayer?
    private var observer: Any?
    private var endObserver: NSObjectProtocol?
    private var uniqueId: String?
    private weak var listener: AbleCreditPlaybackListener?

    func play(applicationId: String, uniqueId: String, listener: AbleCreditPlaybackListener) {
        stop()
        self.uniqueId = uniqueId
        self.listener = listener
        Task {
            do {
                let url = try await AbleCreditCore.shared.getRecordingDownloadUrl(caseApplicationId: applicationId, uniqueId: uniqueId)
                guard self.uniqueId == uniqueId else { return }
                try? AVAudioSession.sharedInstance().setCategory(.playback)
                try? AVAudioSession.sharedInstance().setActive(true)
                let item = AVPlayerItem(url: url)
                let player = AVPlayer(playerItem: item)
                self.player = player
                let asset = item.asset
                let seconds = try? await asset.load(.duration).seconds
                let duration = Int64(((seconds ?? 0).isFinite ? seconds ?? 0 : 0) * 1000)
                listener.onPlaybackStarted(uniqueId: uniqueId, durationMillis: duration)
                observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] time in
                    guard let self, let id = self.uniqueId else { return }
                    self.listener?.onPlaybackProgress(uniqueId: id, positionMillis: Int64(time.seconds * 1000), durationMillis: duration)
                }
                endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.stop() }
                }
                player.play()
            } catch {
                listener.onError(uniqueId: uniqueId, errorCode: 0, message: error.readable)
                self.uniqueId = nil
            }
        }
    }

    func stop() {
        if let observer { player?.removeTimeObserver(observer) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        observer = nil
        endObserver = nil
        player?.pause()
        player = nil
        if let id = uniqueId {
            uniqueId = nil
            listener?.onPlaybackStopped(uniqueId: id)
        }
    }
}

/// `CoreOnlyAudioActivity`: headless recorder built on `AbleCreditCore`.
struct CoreOnlyAudioView: View {
    let applicationId: String
    let reference: String
    @StateObject private var model: CoreAudioModel

    init(applicationId: String, reference: String) {
        self.applicationId = applicationId
        self.reference = reference
        _model = StateObject(wrappedValue: CoreAudioModel(applicationId: applicationId))
    }

    var body: some View {
        VStack(spacing: 0) {
            HeaderBar(title: "Audio — " + (reference.isEmpty ? applicationId : reference))
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Button("Click to view questions") { Router.shared.push(CoreOnlyQuestionsView(applicationId: applicationId)) }
                        .buttonStyle(PillButtonStyle(filled: true)).padding(.bottom, 12)
                    Button("Missed questions") { Router.shared.push(CoreOnlyMissedQuestionsView(applicationId: applicationId)) }
                        .buttonStyle(PillButtonStyle(filled: false)).padding(.bottom, 12)
                    Button(model.isRecording ? "Recording in progress…" : "+ New recording", action: model.newRecording)
                        .buttonStyle(FlatFilledButtonStyle(height: 40))
                        .disabled(model.isRecording || model.startingClick)
                    Text(model.statusLine).font(.rubik(12)).foregroundColor(AC.muted).padding(.top, 8)
                    VStack(spacing: 12) {
                        ForEach(model.rows) { row in rowView(row) }
                    }
                    .padding(.top, 12)
                }
                .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 24)
            }
        }
        .background(AC.white.ignoresSafeArea())
        .onAppear(perform: model.appear)
        .onDisappear(perform: model.disappear)
    }

    private func rowView(_ row: RecordingRow) -> some View {
        let isLive = row.uniqueId == model.activeId && !row.hasAudio
        let isPlaying = model.playingId == row.uniqueId
        let suffix: String
        if isLive {
            suffix = formatElapsed(row.elapsedMillis)
        } else if isPlaying {
            suffix = formatElapsed(model.playbackPosition) + " / " + formatElapsed(row.durationMillis)
        } else {
            suffix = formatElapsed(row.durationMillis)
        }
        var action: (String, () -> Void)?
        if isLive {
            action = ("Stop", { model.stop() })
        } else if row.status == "Captured" || row.status.hasPrefix("Failed") {
            action = ("Upload", { model.upload(row) })
        }

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                if isLive { LiveDot().padding(.trailing, 8) }
                if !isLive && row.hasAudio && !model.isRecording {
                    Button { model.togglePlay(row) } label: {
                        Image(isPlaying ? "ic_pause_line" : "ic_play_line").resizable().renderingMode(.template)
                            .foregroundColor(AC.black).frame(width: 18, height: 18)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(AC.white))
                            .overlay(Circle().stroke(AC.gray400, lineWidth: 1))
                    }
                    .buttonStyle(PressableStyle())
                    .padding(.trailing, 10)
                }
                Text("audio\(row.displayIndex) — \(suffix)").font(.rubik(13, .bold)).foregroundColor(AC.black).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let action {
                    Button(action.0, action: action.1).buttonStyle(TextButtonStyle())
                }
            }
            .frame(minHeight: 36)
            Text(row.status).font(.rubik(11)).foregroundColor(AC.muted).lineLimit(1).padding(.leading, 46).padding(.top, 2)
            if row.status == "Uploading…" {
                let percent = row.uploadProgress ?? 0
                HStack(spacing: 8) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 4).fill(AC.gray200)
                            RoundedRectangle(cornerRadius: 4).fill(AC.black).frame(width: geo.size.width * CGFloat(percent) / 100)
                        }
                    }
                    .frame(height: 6)
                    Text("\(percent)%").font(.rubik(11)).foregroundColor(AC.muted).frame(minWidth: 34, alignment: .trailing)
                }
                .padding(.leading, 46).padding(.top, 6)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .tileCard()
    }
}

/// Pulsing red "live" dot with a glow.
private struct LiveDot: View {
    @State private var pulse = false

    var body: some View {
        ZStack {
            Circle().fill(Color(hex: 0xE53935).opacity(0.2)).frame(width: 18, height: 18)
                .scaleEffect(pulse ? 1.6 : 0.6).opacity(pulse ? 0.15 : 0.9)
                .animation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true), value: pulse)
            Circle().fill(Color(hex: 0xE53935)).frame(width: 9, height: 9)
                .opacity(pulse ? 0.35 : 1)
                .animation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true), value: pulse)
        }
        .frame(width: 18, height: 18)
        .onAppear { pulse = true }
    }
}

/// Pill buttons: filled black or outlined, 48pt, 14pt text.
struct PillButtonStyle: ButtonStyle {
    let filled: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.rubik(14, .medium))
            .foregroundColor(filled ? AC.white : AC.black)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(Capsule().fill(filled ? AC.black : AC.white))
            .overlay(Capsule().stroke(AC.black, lineWidth: filled ? 0 : 1))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}
