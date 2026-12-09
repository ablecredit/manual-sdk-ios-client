import AbleCredit
import SwiftUI

/// `CoreOnlyCasesActivity`: case list for "Core Only — Record, Photos & Report".
struct CoreOnlyCasesView: View {
    private let scenario = Scenario.coreOnlyFullFlow
    @State private var cases: [CaseItem] = []
    @State private var applicantId = ""
    @State private var referenceId = ""
    @State private var loadError: String?
    @State private var loading = false

    var body: some View {
        ScenarioCasesLayout(scenario: scenario, applicantId: $applicantId, referenceId: $referenceId, loadError: loadError,
                            loading: loading, isEmpty: cases.isEmpty, onNewCase: newCase, onLoad: load) {
            ForEach(cases) { item in
                CaseRow(item: item,
                        onTap: { Router.shared.push(CoreOnlyCaseHomeView(applicationId: item.applicationId, reference: item.referenceId)) },
                        onChange: { CasePersona.showChooser(for: item, onUpdated: reload) })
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
                if await CaseActions.create(result, scenario: scenario, toastOnSuccess: "Case created") != nil { reload() }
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
            case .success:
                Toast.show("Case loaded")
                reload()
            case .failure(let error):
                loadError = error.message
                Toast.show(error.message, long: true)
            }
        }
    }
}

/// `CoreOnlyCaseHomeActivity`: audio, one card per photo section, generate report.
struct CoreOnlyCaseHomeView: View {
    let applicationId: String
    let reference: String
    @State private var sectionsStatus = ""
    @State private var sections: [AbleCreditForm] = []
    @State private var reportSubtitle = "Request the report once audio/photos are uploaded"
    @State private var loaded = false

    private var caseLabel: String { reference.isEmpty ? applicationId : reference }

    var body: some View {
        VStack(spacing: 0) {
            TitleHeader(title: "Core Only", subtitle: "Case: \(caseLabel)")
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    CaseHomeCard(icon: "mic.fill", title: "Audio", subtitle: "Record the PD audio for this case") {
                        guard requireId() else { return }
                        Router.shared.push(CoreOnlyAudioView(applicationId: applicationId, reference: reference))
                    }
                    Spacer().frame(height: 16)
                    if !sectionsStatus.isEmpty {
                        Text(sectionsStatus).font(.rubik(13)).foregroundColor(AC.muted).padding(.bottom, 8)
                    }
                    ForEach(sections, id: \.name) { form in
                        CaseHomeCard(icon: "camera.fill", title: formatLabel(form.name), subtitle: "\(form.fields.count) tag(s) — tap to capture") {
                            Router.shared.push(CoreOnlyPhotoSectionView(applicationId: applicationId, reference: reference, sectionName: form.name))
                        }
                    }
                    Spacer().frame(height: 16)
                    CaseHomeCard(icon: "list.bullet.rectangle", title: "Generate Report", subtitle: reportSubtitle, action: confirmReport)
                }
                .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 20)
            }
        }
        .background(AC.white.ignoresSafeArea())
        .onAppear(perform: loadSections)
    }

    private func requireId() -> Bool {
        if applicationId.isEmpty { Toast.show("Case application id is unavailable", long: true) }
        return !applicationId.isEmpty
    }

    private func loadSections() {
        guard !loaded else { return }
        loaded = true
        Task { @MainActor in
            do {
                let forms = try await AbleCreditCore.shared.getPhotoForms(caseApplicationId: applicationId, forceRefresh: false)
                sections = forms.filter { !$0.fields.isEmpty }
                sectionsStatus = sections.isEmpty ? "No photo sections are configured" : "\(sections.count) photo section(s) available"
            } catch {
                sectionsStatus = "Failed to load photo sections: " + error.readable
            }
        }
    }

    private func confirmReport() {
        guard requireId() else { return }
        Overlays.shared.alert(title: "Generate report", message: "Request report generation for this case now?",
                              positive: .init("Generate") {
                                  Task { @MainActor in
                                      do {
                                          try await AbleCreditCore.shared.requestReportGeneration(caseApplicationId: applicationId)
                                          reportSubtitle = "Report requested ✓"
                                          Toast.show("Report requested successfully")
                                      } catch {
                                          Toast.show("Report failed: " + error.readable, long: true)
                                      }
                                  }
                              },
                              negative: .init("Cancel"))
    }
}

/// `item_question_section`: white tile, title, "•  " bullets.
struct QuestionSectionCard: View {
    let title: String
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.rubik(15, .bold)).foregroundColor(AC.black)
            Text(lines.map { "•  " + $0 }.joined(separator: "\n"))
                .font(.rubik(13)).foregroundColor(AC.muted).lineSpacing(4).padding(.top, 8)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18).padding(.vertical, 16)
        .tileCard()
        .padding(.bottom, 14)
    }
}

/// Loading spinner / centred status / scrolling content.
struct LoadStateBody<Content: View>: View {
    let loading: Bool
    let status: String?
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            if loading {
                Spinner(size: 48)
            } else if let status {
                Text(status).font(.rubik(14)).foregroundColor(AC.muted).multilineTextAlignment(.center).padding(.horizontal, 32)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) { content() }
                        .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 24)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// `CoreOnlyQuestionsActivity`: "All questions".
struct CoreOnlyQuestionsView: View {
    let applicationId: String
    @State private var loading = true
    @State private var status: String?
    @State private var sections: [AbleCreditQuestionsSection] = []

    var body: some View {
        VStack(spacing: 0) {
            HeaderBar(title: "All questions")
            LoadStateBody(loading: loading, status: status) {
                ForEach(sections, id: \.key) { QuestionSectionCard(title: $0.title, lines: $0.questions) }
            }
        }
        .background(AC.white.ignoresSafeArea())
        .task {
            do {
                sections = try await AbleCreditCore.shared.getAllQuestions(caseApplicationId: applicationId)
                if sections.isEmpty { status = "No questions available." }
            } catch {
                let message = error.readable
                status = message.isEmpty ? "Could not load questions" : message
            }
            loading = false
        }
    }
}

/// `CoreOnlyMissedQuestionsActivity`: PD score card plus sections scored below 1.
struct CoreOnlyMissedQuestionsView: View {
    let applicationId: String
    @State private var loading = true
    @State private var status: String?
    @State private var score: PdScore?

    var body: some View {
        VStack(spacing: 0) {
            HeaderBar(title: "Missed questions")
            LoadStateBody(loading: loading, status: status) {
                if let score {
                    scoreCard(score)
                    let missed = score.sectionWiseScore.filter(\.isMissed)
                    if missed.isEmpty {
                        Text("No missed sections — all PD questions were answered.").font(.rubik(13)).foregroundColor(AC.muted)
                    } else {
                        ForEach(Array(missed.enumerated()), id: \.offset) { _, section in
                            QuestionSectionCard(title: section.sectionName, lines: section.reason)
                        }
                    }
                }
            }
        }
        .background(AC.white.ignoresSafeArea())
        .task {
            if let result = try? await AbleCreditCore.shared.getMissedQuestions(caseApplicationId: applicationId) {
                score = result
            } else {
                status = "PD is not processed yet."
            }
            loading = false
        }
    }

    private func scoreCard(_ score: PdScore) -> some View {
        let progress = min(max(Double(Int(score.overallScore.rounded())) / 100, 0), 1)
        return VStack(alignment: .leading, spacing: 0) {
            Text("Your PD score").font(.rubik(15, .bold)).foregroundColor(AC.black)
            Text(javaDouble(score.overallScore)).font(.rubik(34, .bold)).foregroundColor(AC.black).padding(.top, 4)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4).fill(AC.gray200)
                    LinearGradient(colors: [AC.scoreStart, AC.scoreEnd], startPoint: .leading, endPoint: .trailing)
                        .frame(width: geo.size.width)
                        .mask(alignment: .leading) { RoundedRectangle(cornerRadius: 4).frame(width: geo.size.width * progress) }
                }
            }
            .frame(height: 8).padding(.top, 10)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [AC.scoreStart, AC.white], startPoint: .leading, endPoint: .trailing))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .padding(.bottom, 18)
    }

    /// `String.valueOf(double)`: always shows a decimal ("72.0").
    private func javaDouble(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e15 ? String(format: "%.1f", value) : "\(value)"
    }
}
