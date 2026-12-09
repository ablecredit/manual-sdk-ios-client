import AbleCredit
import Foundation

/// The six scenario cards, in display order.
enum Scenario: String, CaseIterable, Identifiable {
    case audioPhotos = "audio_photos"
    case audioReport = "audio_report"
    case orchestratorFullFlow = "orchestrator_full_flow"
    case orchestratorCreatePhotos = "orchestrator_create_photos"
    case orchestratorHostSteps = "orchestrator_host_steps"
    case coreOnlyFullFlow = "core_only_full_flow"

    var id: String { rawValue }
    var storageKey: String { rawValue }

    var displayName: String {
        switch self {
        case .audioPhotos: return "Audio UI + Photos UI"
        case .audioReport: return "Audio UI + Generate Report"
        case .orchestratorFullFlow: return "Orchestrator Flow (All Sections)"
        case .orchestratorCreatePhotos: return "Orchestrator Flow (Create Case + Photos)"
        case .orchestratorHostSteps: return "Orchestrator Flow (Validated + Client Screens)"
        case .coreOnlyFullFlow: return "Core Only — Record, Photos & Report"
        }
    }

    var description: String {
        switch self {
        case .audioPhotos, .audioReport: return "choose from one of the scenarios that fits your case"
        case .orchestratorFullFlow: return "create case → record audio → every photo section → generate report, in one call"
        case .orchestratorCreatePhotos: return "create case with a chosen persona → every photo section, in one call — no audio, no report"
        case .orchestratorHostSteps:
            return "create case → audio → photos → 2 client screens → audio → photos → summary (report), with audio + photo validation"
        case .coreOnlyFullFlow:
            return "create case → record audio → capture photos → generate report, using AbleCreditCore only (no ablecredit-ui)"
        }
    }

    var uuid: String {
        switch self {
        case .audioPhotos: return "8f14e45f-ceea-4b47-b1a0-9d1c3b3a1a11"
        case .audioReport: return "c51ce410-c124-4c1a-b8a8-2f9a1e2b7c22"
        case .orchestratorFullFlow: return "3d2f7b6a-1e4c-4a9d-9b7a-6e2d5f8c0a41"
        case .orchestratorCreatePhotos: return "7c1a4e2f-9b3d-4f6a-8c2e-1d5b7a9e3f64"
        case .orchestratorHostSteps: return "5b8e2d4c-3a71-4c0f-9e26-8f1a6d3b7c05"
        case .coreOnlyFullFlow: return "9a3e5c1b-7f2d-4e6a-8b1c-0d4f2a6e9c53"
        }
    }
}

/// A case this app knows about. `applicationId`, `referenceId` and `applicantId` are different
/// identifiers; one is never used in place of another.
struct CaseItem: Codable, Hashable, Identifiable {
    var applicationId: String
    var referenceId: String
    var createdAt: Int64
    var applicantId: String
    var persona: String
    var scenario: String
    var reportGenerated = false

    var id: String { applicationId }

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .medium
        return formatter
    }()

    /// "Persona: X  ·  created Dec 7, 2026, 3:04:05 PM"
    var personaLine: String {
        let date = Date(timeIntervalSince1970: TimeInterval(createdAt) / 1000)
        return "Persona: \(persona.isEmpty ? "not set" : persona)  ·  created \(Self.formatter.string(from: date))"
    }

    static func now() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
}

/// `CasePrefs` / `cases`: one store for every scenario, newest first, upsert by applicationId.
enum CaseRepository {
    private static let key = "CasePrefs.cases"

    static func getAll() -> [CaseItem] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let items = try? JSONDecoder().decode([CaseItem].self, from: data) else { return [] }
        return items.filter { !$0.applicationId.isEmpty }.sorted { $0.createdAt > $1.createdAt }
    }

    static func cases(for scenario: Scenario) -> [CaseItem] {
        getAll().filter { $0.scenario == scenario.storageKey }
    }

    static func saveOrUpdate(_ item: CaseItem) {
        guard !item.applicationId.isEmpty else { return }
        var items = getAll().filter { $0.applicationId != item.applicationId }
        items.append(item)
        UserDefaults.standard.set(try? JSONEncoder().encode(items), forKey: key)
    }

    static func latest(_ applicationId: String) -> CaseItem? {
        getAll().first { $0.applicationId == applicationId }
    }

    static func clear() { UserDefaults.standard.removeObject(forKey: key) }
}

/// Ids from a case response. Missing values become "".
struct ResolvedCase {
    let applicationId: String
    let referenceId: String
    let applicantId: String
    let persona: String

    init(_ response: AbleCreditCaseResponse) {
        let application = try? response.data.resolvedApplication()
        applicationId = application?.id ?? ""
        referenceId = application?.referenceId ?? ""
        applicantId = application?.applicantId ?? ""
        persona = application?.persona ?? ""
    }
}

/// `CasePersona`: re-reads the persona from the server and stores it.
enum CasePersona {
    static func refresh(_ item: CaseItem) async -> CaseItem {
        guard !item.referenceId.trimmingCharacters(in: .whitespaces).isEmpty,
              !item.applicantId.trimmingCharacters(in: .whitespaces).isEmpty,
              let response = try? await AbleCreditCore.shared.getCaseByReferenceAndApplicant(
                referenceId: item.referenceId, applicantId: item.applicantId) else { return item }
        let persona = (try? response.data.resolvedApplication().persona) ?? nil
        guard let persona else { return item }
        var latest = CaseRepository.latest(item.applicationId) ?? item
        if latest.persona != persona {
            latest.persona = persona
            CaseRepository.saveOrUpdate(latest)
        }
        return latest
    }

    /// Returns true when any persona changed.
    static func refreshAll(_ items: [CaseItem]) async -> Bool {
        var changed = false
        for item in items {
            let refreshed = await refresh(item)
            if refreshed.persona != item.persona { changed = true }
        }
        return changed
    }

    /// Persona tags configured in the org's forms (excludes "common").
    static func selectablePersonas() async throws -> [String] {
        let forms = try await AbleCreditCore.shared.getForms(forceRefresh: false, imageFormsOnly: false)
        return AbleCreditPersonaResolver.selectablePersonas(forms)
    }

    /// The "Change" button flow shared by every case list.
    @MainActor
    static func showChooser(for item: CaseItem, onUpdated: @escaping () -> Void) {
        Task {
            let refreshed = await refresh(item)
            let personas: [String]
            do {
                personas = try await selectablePersonas()
            } catch {
                Toast.show(error.readable, long: true)
                return
            }
            if personas.isEmpty {
                Toast.show("No persona tags configured for your organisation", long: true)
                return
            }
            PersonaPicker.show(personas: personas, current: refreshed.persona) { persona in
                Task {
                    do {
                        _ = try await AbleCreditCore.shared.updatePersona(
                            referenceId: refreshed.referenceId, applicantId: refreshed.applicantId, persona: persona)
                        var updated = CaseRepository.latest(refreshed.applicationId) ?? refreshed
                        updated.persona = persona
                        CaseRepository.saveOrUpdate(updated)
                        Toast.show("Persona updated to \(persona)")
                        onUpdated()
                    } catch {
                        Toast.show(error.readable, long: true)
                    }
                }
            }
        }
    }
}

/// `PhotoSections.fetch`: photo section names for a persona.
enum PhotoSections {
    static func fetch(forceRefresh: Bool, persona: String?) async -> [String] {
        guard let forms = try? await AbleCreditCore.shared.getForms(forceRefresh: forceRefresh, imageFormsOnly: true) else { return [] }
        return AbleCreditPersonaResolver.resolveOnePerName(forms, persona: persona).map(\.name)
    }
}

/// `formatLabel`: "business_photos" → "Business Photos".
func formatLabel(_ raw: String) -> String {
    raw.replacingOccurrences(of: "_", with: " ")
        .split(separator: " ")
        .map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }
        .joined(separator: " ")
}

/// `DurationFormatter.formatElapsedMillis`.
func formatElapsed(_ millis: Int64) -> String {
    let total = max(millis / 1000, 0)
    let hours = total / 3600, minutes = (total % 3600) / 60, seconds = total % 60
    return hours > 0 ? String(format: "%02d:%02d:%02d", hours, minutes, seconds) : String(format: "%02d:%02d", minutes, seconds)
}
