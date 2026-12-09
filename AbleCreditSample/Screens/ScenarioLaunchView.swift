import AbleCredit
import SwiftUI

/// `ScenarioLaunchActivity` (AUDIO_PHOTOS / AUDIO_REPORT) and `CoreOnlyCasesActivity` share this layout.
struct ScenarioCasesLayout<Rows: View>: View {
    let scenario: Scenario
    @Binding var applicantId: String
    @Binding var referenceId: String
    let loadError: String?
    let loading: Bool
    let isEmpty: Bool
    let onNewCase: () -> Void
    let onLoad: () -> Void
    @ViewBuilder let rows: () -> Rows

    var body: some View {
        VStack(spacing: 0) {
            HeaderBar(title: scenario.displayName, centered: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(scenario.description).font(.rubik(13)).foregroundColor(AC.muted).fixedSize(horizontal: false, vertical: true)
                    ScenarioIdRow(uuid: scenario.uuid).padding(.top, 8)
                    Button("+ New case", action: onNewCase).buttonStyle(FlatFilledButtonStyle(height: 48)).padding(.top, 16)
                    LoadCaseBlock(applicantId: $applicantId, referenceId: $referenceId, error: loadError, busy: loading, onLoad: onLoad)
                        .padding(.top, 24)
                    Text("Cases").font(.rubik(18, .bold)).foregroundColor(AC.black).padding(.top, 24)
                    if isEmpty {
                        Text("No cases yet for this scenario. Tap \"+ New case\" to create one.")
                            .font(.rubik(13)).foregroundColor(AC.muted).padding(.top, 12).fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(spacing: 0) { rows() }.padding(.top, 12)
                }
                .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 20)
            }
        }
        .background(AC.white.ignoresSafeArea())
    }
}

struct ScenarioLaunchView: View {
    let scenario: Scenario
    @State private var cases: [CaseItem] = []
    @State private var applicantId = ""
    @State private var referenceId = ""
    @State private var loadError: String?
    @State private var loading = false
    @State private var generating: Set<String> = []

    var body: some View {
        ScenarioCasesLayout(scenario: scenario, applicantId: $applicantId, referenceId: $referenceId, loadError: loadError,
                            loading: loading, isEmpty: cases.isEmpty, onNewCase: newCase, onLoad: load) {
            ForEach(cases) { item in
                CaseRow(item: item, showGenerateReport: scenario == .audioPhotos, generating: generating.contains(item.applicationId),
                        onTap: { Router.shared.push(CaseHomeView(applicationId: item.applicationId, reference: item.referenceId, scenario: scenario)) },
                        onChange: { CasePersona.showChooser(for: item, onUpdated: reload) },
                        onGenerateReport: {
                            generating.insert(item.applicationId)
                            CaseActions.generateReport(item) { _ in
                                generating.remove(item.applicationId)
                                reload()
                            }
                        })
            }
        }
        .onAppear {
            reload()
            Task { if await CasePersona.refreshAll(cases) { reload() } }
        }
    }

    private func reload() { cases = CaseRepository.cases(for: scenario) }

    private func newCase() {
        CreateLoanDialog.show { result in
            Task { @MainActor in
                guard let item = await CaseActions.create(result, scenario: scenario) else { return }
                Router.shared.replaceTop(CaseHomeView(applicationId: item.applicationId, reference: item.referenceId, scenario: scenario))
            }
        }
    }

    private func load() {
        loadError = nil
        let applicant = trimmed(applicantId), reference = trimmed(referenceId)
        guard !applicant.isEmpty, !reference.isEmpty else {
            loadError = "Enter both applicant id and reference id"
            Toast.show(loadError!, long: true)
            return
        }
        loading = true
        Task { @MainActor in
            let result = await CaseActions.load(applicantId: applicant, referenceId: reference, scenario: scenario, preferTyped: true)
            loading = false
            switch result {
            case .success(let item):
                Router.shared.replaceTop(CaseHomeView(applicationId: item.applicationId, reference: item.referenceId, scenario: scenario))
            case .failure(let error):
                loadError = error.message
                Toast.show(error.message, long: true)
            }
        }
    }
}

/// `CaseHomeActivity`: opens the SDK's bundled audio and photo screens for one case.
struct CaseHomeView: View {
    let applicationId: String
    let reference: String
    let scenario: Scenario
    @State private var forms: [AbleCreditForm] = []
    @State private var photosVisible = true
    @State private var photosSubtitle = "Loading photo sections…"
    @State private var loaded = false

    var body: some View {
        VStack(spacing: 0) {
            TitleHeader(title: scenario.displayName, subtitle: "Case: \(reference)")
            VStack(spacing: 0) {
                CaseHomeCard(icon: "mic.fill", title: "Audio", subtitle: "Record the PD audio for this case", action: openAudio)
                Spacer().frame(height: 16)
                if scenario == .audioPhotos && photosVisible {
                    CaseHomeCard(icon: "camera.fill", title: "Photos", subtitle: photosSubtitle, action: openPhotos)
                }
                Spacer().frame(height: 16)
            }
            .padding(.horizontal, 20).padding(.top, 12)
            Spacer()
        }
        .background(AC.white.ignoresSafeArea())
        .onAppear(perform: loadForms)
    }

    private func loadForms() {
        guard !loaded, scenario == .audioPhotos else { return }
        loaded = true
        Task { @MainActor in
            do {
                forms = try await AbleCreditCore.shared.getPhotoForms(caseApplicationId: applicationId, forceRefresh: false)
                if forms.isEmpty { photosVisible = false } else { photosSubtitle = "Capture photos for this case" }
            } catch {
                photosVisible = false
            }
        }
    }

    private func openAudio() {
        guard !applicationId.isEmpty else { Toast.show("Case application id is unavailable", long: true); return }
        guard let presenter = Presenter.top else { return }
        var docked: AbleCreditDockedButton?
        if scenario == .audioReport {
            let id = applicationId
            docked = AbleCreditDockedButton(label: "Generate Report", isGenerateReport: true) {
                Task { @MainActor in
                    do {
                        try await AbleCreditCore.shared.requestReportGeneration(caseApplicationId: id)
                        Toast.show("Report requested successfully")
                    } catch {
                        Toast.show("Report failed: " + error.readable, long: true)
                    }
                }
            }
        }
        AbleCreditScreens.recordAudio(from: presenter, caseApplicationId: applicationId, dockedButton: docked)
    }

    private func openPhotos() {
        guard !applicationId.isEmpty else { Toast.show("Case application id is unavailable", long: true); return }
        guard !forms.isEmpty else { Toast.show("No photo sections available"); return }
        if forms.count == 1 {
            capture(forms[0].name)
        } else {
            Overlays.shared.list(title: "Select section", items: forms.map { $0.label ?? $0.name }) { capture(forms[$0].name) }
        }
    }

    private func capture(_ section: String) {
        guard let presenter = Presenter.top else { return }
        AbleCreditScreens.capturePhotos(from: presenter, caseApplicationId: applicationId, sectionName: section)
    }
}
