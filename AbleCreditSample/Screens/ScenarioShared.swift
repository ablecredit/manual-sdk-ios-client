import AbleCredit
import SwiftUI
import UIKit

/// "Load existing case": applicant id + reference id, grey error line, "Load Case" with a spinner.
struct LoadCaseBlock: View {
    @Binding var applicantId: String
    @Binding var referenceId: String
    let error: String?
    let busy: Bool
    let onLoad: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Load existing case").font(.rubik(14, .bold)).foregroundColor(AC.black)
            Text("Look up a case already created elsewhere by its applicant id and reference id.")
                .font(.rubik(13)).foregroundColor(AC.muted).padding(.top, 4)
                .fixedSize(horizontal: false, vertical: true)
            OutlinedTextField(label: "Applicant id", text: $applicantId, capitalization: .never, autocorrect: false)
                .padding(.top, 12)
            OutlinedTextField(label: "Reference id", text: $referenceId, capitalization: .never, autocorrect: false)
                .padding(.top, 12)
            if let error {
                Text(error).font(.rubik(13)).foregroundColor(AC.muted).padding(.top, 8)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 12) {
                Button("Load Case", action: onLoad)
                    .buttonStyle(FlatButtonStyle(height: 36, fullWidth: false))
                    .frame(height: 48)
                    .disabled(busy)
                if busy { Spinner(size: 20) }
            }
            .padding(.top, 12)
        }
    }
}

/// Case-level calls shared by the scenario screens.
enum CaseActions {
    /// `createNewCase` with the dialog payload. Returns the saved case, or nil after showing a toast.
    @MainActor
    static func create(_ result: CreateLoanResult, scenario: Scenario, toastOnSuccess: String? = nil) async -> CaseItem? {
        do {
            let response = try await AbleCreditCore.shared.createNewCase(result.payload.objectPayload)
            let resolved = ResolvedCase(response)
            guard !resolved.applicationId.isEmpty else {
                Toast.show("Case created but application id is unavailable", long: true)
                return nil
            }
            let item = CaseItem(applicationId: resolved.applicationId, referenceId: result.loanReference, createdAt: CaseItem.now(),
                                applicantId: resolved.applicantId, persona: resolved.persona, scenario: scenario.storageKey)
            CaseRepository.saveOrUpdate(item)
            if let toastOnSuccess { Toast.show(toastOnSuccess) }
            return item
        } catch {
            Toast.show(error.readable, long: true)
            return nil
        }
    }

    /// `getCaseByReferenceAndApplicant`. Saves with `referenceFallback` when the server reference is blank
    /// (or always, when `preferTyped`).
    static func load(applicantId: String, referenceId: String, scenario: Scenario, preferTyped: Bool) async -> Result<CaseItem, SampleError> {
        do {
            let response = try await AbleCreditCore.shared.getCaseByReferenceAndApplicant(referenceId: referenceId, applicantId: applicantId)
            let resolved = ResolvedCase(response)
            guard !resolved.applicationId.isEmpty else {
                return .failure(SampleError("Case loaded but application id is unavailable"))
            }
            let reference = preferTyped || resolved.referenceId.isEmpty ? referenceId : resolved.referenceId
            let item = CaseItem(applicationId: resolved.applicationId, referenceId: reference, createdAt: CaseItem.now(),
                                applicantId: resolved.applicantId, persona: resolved.persona, scenario: scenario.storageKey)
            CaseRepository.saveOrUpdate(item)
            return .success(item)
        } catch {
            return .failure(SampleError(error.readable))
        }
    }

    /// Row "Generate report": marks the case once the request is accepted.
    @MainActor
    static func generateReport(_ item: CaseItem, keepAudioValidation: Bool = true, done: @escaping (Bool) -> Void) {
        Task {
            do {
                try await AbleCreditCore.shared.requestReportGeneration(caseApplicationId: item.applicationId,
                                                                        keepAudioValidation: keepAudioValidation)
                var updated = CaseRepository.latest(item.applicationId) ?? item
                updated.reportGenerated = true
                CaseRepository.saveOrUpdate(updated)
                Toast.show("Report requested successfully")
                done(true)
            } catch {
                Toast.show("Report failed: " + error.readable, long: true)
                done(false)
            }
        }
    }
}

extension PJ {
    /// Top-level object as the SDK's payload type.
    var objectPayload: [String: JSONValue] {
        if case .object(let dict) = jsonValue { return dict }
        return [:]
    }
}

/// Flow listener with closures. `AbleCreditFlowConfig` holds its listener weakly, so the running one is kept here.
final class SampleFlowListener: AbleCreditFlowListener {
    static var running: SampleFlowListener?

    var caseCreated: (@MainActor (String, AbleCreditCaseResponse) -> Void)?
    var completed: (@MainActor (String) -> Void)?
    var failed: (@MainActor (AbleCreditFlowStep, AbleCreditError) -> Void)?
    var hostStep: (@MainActor (UIViewController, String, AbleCreditFlowDirection, AbleCreditFlowController) -> Void)?

    func onCaseCreated(applicationId: String, response: AbleCreditCaseResponse) {
        Task { @MainActor in caseCreated?(applicationId, response) }
    }
    func onFlowCompleted(applicationId: String) { Task { @MainActor in completed?(applicationId) } }
    func onFlowFailed(step: AbleCreditFlowStep, error: AbleCreditError) { Task { @MainActor in failed?(step, error) } }
    func onStepCompleted(step: AbleCreditFlowStep) {}
    func onFlowClosed(step: AbleCreditFlowStep?, applicationId: String?) {}

    func onHostStep(presenter: UIViewController, applicationId: String, direction: AbleCreditFlowDirection,
                    controller: AbleCreditFlowController) {
        Task { @MainActor in
            if let hostStep {
                hostStep(presenter, applicationId, direction, controller)
            } else if direction == .forward {
                controller.proceed()
            } else {
                controller.back()
            }
        }
    }

    /// Saves the case the flow created, tagged with `scenario`.
    static func saveCreated(_ response: AbleCreditCaseResponse, applicationId: String, fallbackReference: String, scenario: Scenario) {
        let resolved = ResolvedCase(response)
        let reference = resolved.referenceId.isEmpty ? fallbackReference : resolved.referenceId
        CaseRepository.saveOrUpdate(CaseItem(applicationId: applicationId, referenceId: reference, createdAt: CaseItem.now(),
                                             applicantId: resolved.applicantId, persona: resolved.persona, scenario: scenario.storageKey))
    }
}

enum FlowLauncher {
    /// Builds the config and starts the bundled flow over the top screen. Returns an error message on failure.
    @MainActor
    static func start(target: AbleCreditFlowConfig.Target, steps: [AbleCreditFlowStep], listener: SampleFlowListener,
                      photoValidation: AbleCreditPhotoValidation? = nil, audioValidation: AbleCreditAudioValidation? = nil,
                      generateReportOn: AbleCreditFlowStep? = nil) -> String? {
        do {
            let config = try AbleCreditFlowConfig(target: target, steps: steps, listener: listener, photoValidation: photoValidation,
                                                  audioValidation: audioValidation, generateReportOn: generateReportOn)
            guard let presenter = Presenter.top else { return "No screen to present from" }
            SampleFlowListener.running = listener
            AbleCreditScreens.startCaseFlow(from: presenter, config: config)
            return nil
        } catch {
            return error.readable
        }
    }
}

func trimmed(_ value: String) -> String { value.trimmingCharacters(in: .whitespacesAndNewlines) }
