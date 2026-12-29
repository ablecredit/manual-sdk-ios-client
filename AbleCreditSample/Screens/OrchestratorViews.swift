import AbleCredit
import SwiftUI
import UIKit

/// Shared skeleton of the three orchestrator scenario screens.
struct OrchestratorLayout<Rows: View>: View {
    let title: String
    let description: String
    var status: String?
    let error: String?
    let busy: Bool
    @Binding var applicantId: String
    @Binding var referenceId: String
    let loadError: String?
    let loading: Bool
    let isEmpty: Bool
    let onCreate: () -> Void
    let onLoad: () -> Void
    @ViewBuilder let rows: () -> Rows

    var body: some View {
        VStack(spacing: 0) {
            TitleHeader(title: title)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(description).font(.rubik(13)).foregroundColor(AC.muted).fixedSize(horizontal: false, vertical: true)
                    if let status, !status.isEmpty {
                        Text(status).font(.rubik(13, .bold)).foregroundColor(AC.greenDark).padding(.top, 12)
                    }
                    if let error {
                        Text(error).font(.rubik(13)).foregroundColor(AC.muted).padding(.top, 8).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 12) {
                        Button("Create case & run flow", action: onCreate)
                            .buttonStyle(FlatFilledButtonStyle(height: 48))
                            .disabled(busy)
                        if busy { Spinner(size: 24) }
                    }
                    .padding(.top, 16)
                    LoadCaseBlock(applicantId: $applicantId, referenceId: $referenceId, error: loadError, busy: loading, onLoad: onLoad)
                        .padding(.top, 24)
                    Text("Cases").font(.rubik(16, .bold)).foregroundColor(AC.black).padding(.top, 24)
                    if isEmpty {
                        Text("No cases yet.").font(.rubik(13)).foregroundColor(AC.muted).padding(.top, 8)
                    }
                    VStack(spacing: 0) { rows() }.padding(.top, 8)
                }
                .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 20)
            }
        }
        .background(AC.white.ignoresSafeArea())
    }
}

/// State and actions every orchestrator screen shares.
@MainActor
final class OrchestratorModel: ObservableObject {
    let scenario: Scenario
    @Published var cases: [CaseItem] = []
    @Published var error: String?
    @Published var busy = false
    @Published var applicantId = ""
    @Published var referenceId = ""
    @Published var loadError: String?
    @Published var loading = false
    @Published var generating: Set<String> = []
    @Published var status: String?
    @Published var selectedId: String?

    init(scenario: Scenario) { self.scenario = scenario }

    func reload() { cases = CaseRepository.cases(for: scenario) }

    func appear(resetBusy: Bool) {
        if resetBusy { busy = false }
        reload()
        Task { if await CasePersona.refreshAll(cases) { reload() } }
    }

    func failed(_ message: String) {
        busy = false
        error = message
        Toast.show(message, long: true)
    }

    func load() {
        loadError = nil
        let applicant = trimmed(applicantId), reference = trimmed(referenceId)
        guard !applicant.isEmpty, !reference.isEmpty else {
            loadError = "Enter both applicant id and reference id"
            Toast.show(loadError!, long: true)
            return
        }
        loading = true
        Task {
            let result = await CaseActions.load(applicantId: applicant, referenceId: reference, scenario: scenario, preferTyped: false)
            loading = false
            switch result {
            case .success:
                Toast.show("Case loaded")
                reload()
            case .failure(let error):
                loadError = error.message
                Toast.show(error.message, long: true)
            }
        }
    }

    func generateReport(_ item: CaseItem) {
        generating.insert(item.applicationId)
        // The create case + photos flow records no audio, so its report must not require any.
        CaseActions.generateReport(item, keepAudioValidation: scenario != .orchestratorCreatePhotos) { [weak self] _ in
            self?.generating.remove(item.applicationId)
            self?.reload()
        }
    }

    /// Listener that saves the created case and reports the end of the flow.
    func listener(fallbackReference: String, completed: @escaping @MainActor () -> Void,
                  failed: @escaping @MainActor (AbleCreditFlowStep, AbleCreditError) -> Void) -> SampleFlowListener {
        let listener = SampleFlowListener()
        let scenario = scenario
        listener.caseCreated = { [weak self] applicationId, response in
            SampleFlowListener.saveCreated(response, applicationId: applicationId, fallbackReference: fallbackReference, scenario: scenario)
            self?.reload()
        }
        listener.completed = { _ in completed() }
        listener.failed = failed
        return listener
    }

    func rows(showGenerateReport: Bool, onTap: @escaping (CaseItem) -> Void) -> some View {
        ForEach(cases) { item in
            CaseRow(item: item, referencePrefix: item.applicationId == self.selectedId ? "✓  " : "",
                    showGenerateReport: showGenerateReport, generating: self.generating.contains(item.applicationId),
                    onTap: { onTap(item) },
                    onChange: { CasePersona.showChooser(for: item) { [weak self] in self?.reload() } },
                    onGenerateReport: { [weak self] in self?.generateReport(item) })
        }
    }
}

// MARK: - Orchestrator Flow (All Sections)

struct FullCaseFlowScenarioView: View {
    @StateObject private var model = OrchestratorModel(scenario: .orchestratorFullFlow)

    var body: some View {
        OrchestratorLayout(title: "Orchestrator Flow (All Sections)",
                           description: "create case → record audio → every photo section → generate report, in one call",
                           status: model.status, error: model.error, busy: model.busy,
                           applicantId: $model.applicantId, referenceId: $model.referenceId, loadError: model.loadError,
                           loading: model.loading, isEmpty: model.cases.isEmpty, onCreate: create, onLoad: model.load) {
            model.rows(showGenerateReport: false, onTap: openCase)
        }
        .onAppear { model.appear(resetBusy: false) }
    }

    private var flowListener: (String) -> SampleFlowListener {
        { reference in
            model.listener(fallbackReference: reference,
                           completed: { Toast.show("Flow completed", long: true) },
                           failed: { step, error in Toast.show("Flow failed at \(step): \(error.message)", long: true) })
        }
    }

    private func create() {
        CreateLoanDialog.show(title: "Client screen") { input in
            Task { @MainActor in
                model.error = nil
                model.busy = true
                let sections = await PhotoSections.fetch(forceRefresh: false, persona: input.businessModel)
                model.busy = false
                guard !sections.isEmpty else {
                    Toast.show("No photo sections configured for this business model", long: true)
                    return
                }
                let steps: [AbleCreditFlowStep] = [.createCase, .recordAudio] + sections.map { .capturePhotos($0) } + [.generateReport]
                if let message = FlowLauncher.start(target: .newCase(payload: input.payload.objectPayload), steps: steps,
                                                    listener: flowListener(input.loanReference)) {
                    model.failed(message)
                }
            }
        }
    }

    private func openCase(_ item: CaseItem) {
        model.error = nil
        model.busy = true
        Task { @MainActor in
            let refreshed = await CasePersona.refresh(item)
            model.status = "Selected case: \(refreshed.referenceId)"
            model.selectedId = refreshed.applicationId
            model.reload()
            let sections = (try? await AbleCreditCore.shared.getPhotoForms(caseApplicationId: refreshed.applicationId, forceRefresh: false))?
                .map(\.name) ?? []
            model.busy = false
            guard !sections.isEmpty else {
                model.failed("No photo sections returned by the server for this case's persona")
                return
            }
            let steps: [AbleCreditFlowStep] = [.recordAudio] + sections.map { .capturePhotos($0) } + [.generateReport]
            if let message = FlowLauncher.start(target: .knownCase(applicationId: refreshed.applicationId), steps: steps,
                                                listener: flowListener("")) {
                model.failed(message)
            }
        }
    }
}

// MARK: - Orchestrator Flow (Create Case + Photos)

struct CreateCasePhotosScenarioView: View {
    @StateObject private var model = OrchestratorModel(scenario: .orchestratorCreatePhotos)

    var body: some View {
        OrchestratorLayout(title: Scenario.orchestratorCreatePhotos.displayName,
                           description: Scenario.orchestratorCreatePhotos.description,
                           error: model.error, busy: model.busy,
                           applicantId: $model.applicantId, referenceId: $model.referenceId, loadError: model.loadError,
                           loading: model.loading, isEmpty: model.cases.isEmpty, onCreate: create, onLoad: model.load) {
            model.rows(showGenerateReport: true, onTap: openCase)
        }
        .onAppear { model.appear(resetBusy: true) }
    }

    private func listener(_ reference: String) -> SampleFlowListener {
        model.listener(fallbackReference: reference,
                       completed: { [model] in
                           model.busy = false
                           Toast.show("Flow completed", long: true)
                           model.reload()
                       },
                       failed: { [model] _, error in model.failed(error.message) })
    }

    private func create() {
        CreateLoanDialog.show(title: "Client screen") { input in
            Task { @MainActor in
                model.error = nil
                model.busy = true
                let sections = await PhotoSections.fetch(forceRefresh: true, persona: input.businessModel)
                guard !sections.isEmpty else {
                    model.failed("No photo sections configured for this business model")
                    return
                }
                if let message = FlowLauncher.start(target: .newCase(payload: input.payload.objectPayload),
                                                    steps: [.createCase] + sections.map { .capturePhotos($0) },
                                                    listener: listener(input.loanReference)) {
                    model.failed(message)
                }
            }
        }
    }

    private func openCase(_ item: CaseItem) {
        model.error = nil
        model.busy = true
        Task { @MainActor in
            let refreshed = await CasePersona.refresh(item)
            let sections = await PhotoSections.fetch(forceRefresh: false, persona: refreshed.persona.isEmpty ? nil : refreshed.persona)
            guard !sections.isEmpty else {
                model.failed("No photo sections configured for this case's persona")
                return
            }
            if let message = FlowLauncher.start(target: .knownCase(applicationId: refreshed.applicationId),
                                                steps: sections.map { .capturePhotos($0) }, listener: listener(refreshed.referenceId)) {
                model.failed(message)
            }
        }
    }
}

// MARK: - Orchestrator Flow (Validated + Client Screens)

struct HostStepScenarioView: View {
    @StateObject private var model = OrchestratorModel(scenario: .orchestratorHostSteps)
    private static let minAudio = 2
    private static let minPhotos = 2

    private static let description = """
    Tap Create Case to fill in the case payload; the flow then runs with audio and photo validation and two client screens in the middle, ending on the summary screen where the report is triggered.

    •  Create Case — business model entered is used as persona
    •  Record Audio — at least \(minAudio) recordings
    •  Capture Photos — first configured section, at least \(minPhotos) photos
    •  Client screen 1 → Client screen 2
    •  Record Audio + Capture Photos again (same validation)
    •  Summary — Generate Report
    """

    var body: some View {
        OrchestratorLayout(title: Scenario.orchestratorHostSteps.displayName, description: Self.description,
                           error: model.error, busy: model.busy,
                           applicantId: $model.applicantId, referenceId: $model.referenceId, loadError: model.loadError,
                           loading: model.loading, isEmpty: model.cases.isEmpty, onCreate: create, onLoad: model.load) {
            model.rows(showGenerateReport: false, onTap: openCase)
        }
        .onAppear { model.appear(resetBusy: true) }
    }

    private func stepsFor(_ section: String) -> [AbleCreditFlowStep] {
        [.recordAudio, .capturePhotos(section), .host, .recordAudio, .capturePhotos(section), .generateReport]
    }

    private func start(target: AbleCreditFlowConfig.Target, steps: [AbleCreditFlowStep], reference: String) {
        let listener = model.listener(fallbackReference: reference,
                                      completed: { [model] in
                                          model.busy = false
                                          Toast.show("Flow completed", long: true)
                                          model.reload()
                                      },
                                      failed: { [model] _, error in model.failed(error.message) })
        listener.hostStep = { presenter, applicationId, _, controller in
            ClientChain.start(from: presenter, applicationId: applicationId, controller: controller)
        }
        if let message = FlowLauncher.start(target: target, steps: steps, listener: listener,
                                            photoValidation: AbleCreditPhotoValidation(minCount: Self.minPhotos),
                                            audioValidation: AbleCreditAudioValidation(minCount: Self.minAudio),
                                            generateReportOn: .generateReport) {
            model.failed(message)
        }
    }

    private func create() {
        CreateLoanDialog.show(title: "Client screen") { input in
            Task { @MainActor in
                model.error = nil
                model.busy = true
                let sections = await PhotoSections.fetch(forceRefresh: false, persona: input.businessModel)
                guard let first = sections.first else {
                    model.failed("No photo sections configured for this business model")
                    return
                }
                start(target: .newCase(payload: input.payload.objectPayload), steps: [.createCase] + stepsFor(first),
                      reference: input.loanReference)
            }
        }
    }

    private func openCase(_ item: CaseItem) {
        model.error = nil
        model.busy = true
        Task { @MainActor in
            let refreshed = await CasePersona.refresh(item)
            let sections = await PhotoSections.fetch(forceRefresh: false, persona: refreshed.persona.isEmpty ? nil : refreshed.persona)
            guard let first = sections.first else {
                model.failed("No photo sections returned for this case's persona")
                return
            }
            start(target: .knownCase(applicationId: refreshed.applicationId), steps: stepsFor(first), reference: refreshed.referenceId)
        }
    }
}

// MARK: - Client screens (host step)

/// `ClientChainActivity`: two client screens shown at the flow's host step.
enum ClientChain {
    @MainActor
    static func start(from presenter: UIViewController, applicationId: String, controller: AbleCreditFlowController) {
        let navigation = UINavigationController()
        navigation.setNavigationBarHidden(true, animated: false)
        navigation.modalPresentationStyle = .fullScreen
        navigation.viewControllers = [screen(0, applicationId: applicationId, controller: controller, navigation: navigation)]
        presenter.present(navigation, animated: true)
    }

    @MainActor
    private static func screen(_ position: Int, applicationId: String, controller: AbleCreditFlowController,
                               navigation: UINavigationController) -> UIViewController {
        let view = ClientScreenView(
            position: position, applicationId: applicationId,
            onBack: { [weak navigation] in
                if position == 0 { controller.back() } else { navigation?.popViewController(animated: true) }
            },
            onNext: { [weak navigation] in
                guard let navigation else { return }
                navigation.pushViewController(screen(1, applicationId: applicationId, controller: controller, navigation: navigation),
                                              animated: true)
            },
            onResume: { controller.proceed() },
            onFinish: { controller.finishFlow() })
        return UIHostingController(rootView: view.overlayHost().preferredColorScheme(.light))
    }
}

struct ClientScreenView: View {
    let position: Int
    let applicationId: String
    let onBack: () -> Void
    let onNext: () -> Void
    let onResume: () -> Void
    let onFinish: () -> Void

    private var isLast: Bool { position == 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TitleHeader(title: "Client screen \(position + 1) of 2", onBack: onBack)
            VStack(alignment: .leading, spacing: 0) {
                Text("Application ID").font(.rubik(12)).foregroundColor(AC.muted)
                Text(applicationId.isEmpty ? "(no application ID)" : applicationId).font(.rubik(15, .bold)).foregroundColor(AC.black)
                    .padding(.top, 4)
                Text(isLast
                     ? "Last client screen. Resume SDK continues with audio + photos round 2 on top of this chain; back from there walks client screen 2 → 1 → photos."
                     : "Next opens client screen 2; system back pops this chain natively.")
                    .font(.rubik(13)).foregroundColor(AC.muted).padding(.top, 16).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color(hex: 0xFFF3CD)))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color(hex: 0x856404), lineWidth: 1))
            .padding(20)

            Button(isLast ? "Resume SDK" : "Next client screen", action: isLast ? onResume : onNext)
                .buttonStyle(FlatFilledButtonStyle(height: 52))
                .padding(.horizontal, 20)
            if isLast {
                Button("Resume SDK (drop client screens)", action: onResume)
                    .buttonStyle(FlatButtonStyle(height: 40)).frame(height: 52)
                    .padding(.horizontal, 20).padding(.top, 12)
                Button("Finish flow", action: onFinish)
                    .buttonStyle(FlatButtonStyle(height: 40)).frame(height: 52)
                    .padding(.horizontal, 20).padding(.top, 12)
            }
            Spacer()
        }
        .background(AC.white.ignoresSafeArea())
    }
}
