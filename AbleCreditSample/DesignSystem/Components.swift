import AbleCredit
import SwiftUI

// MARK: - Router (Android activity stack: push, finish, clear task)

@MainActor
final class Router: ObservableObject {
    static let shared = Router()

    struct Entry: Identifiable {
        let id = UUID()
        let view: AnyView
    }

    @Published private(set) var stack: [Entry] = []

    func push<V: View>(_ view: V) {
        withAnimation(.easeOut(duration: 0.25)) { stack.append(Entry(view: AnyView(view))) }
    }

    /// `finish()`: closes the top screen.
    func pop() {
        guard stack.count > 1 else { return }
        withAnimation(.easeOut(duration: 0.22)) { _ = stack.removeLast() }
    }

    /// `startActivity(next); finish()`.
    func replaceTop<V: View>(_ view: V) {
        withAnimation(.easeOut(duration: 0.25)) {
            if !stack.isEmpty { stack.removeLast() }
            stack.append(Entry(view: AnyView(view)))
        }
    }

    /// `FLAG_ACTIVITY_CLEAR_TASK`.
    func reset<V: View>(_ view: V) {
        stack = [Entry(view: AnyView(view))]
    }
}

struct RouterView: View {
    @ObservedObject var router = Router.shared

    var body: some View {
        ZStack {
            ForEach(Array(router.stack.enumerated()), id: \.element.id) { index, entry in
                entry.view
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(AC.white.ignoresSafeArea())
                    .zIndex(Double(index))
                    .transition(.move(edge: .trailing))
                    .allowsHitTesting(index == router.stack.count - 1)
            }
        }
    }
}

// MARK: - Headers

/// Back arrow: 40×40 button, 24pt `ic_arrow_back` tinted black.
struct BackButton: View {
    var action: () -> Void = { Router.shared.pop() }

    var body: some View {
        Button(action: action) {
            Image("ic_arrow_back").renderingMode(.template).foregroundColor(AC.black)
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("Back")
    }
}

/// Pattern A: 56pt bar, horizontal padding 8, back at the start, 16pt bold title.
struct HeaderBar: View {
    let title: String
    var centered = false
    var onBack: () -> Void = { Router.shared.pop() }

    var body: some View {
        ZStack(alignment: centered ? .center : .leading) {
            HStack { BackButton(action: onBack); Spacer() }
            Text(title).font(.rubik(16, .bold)).foregroundColor(AC.black).lineLimit(1)
                .padding(.leading, centered ? 48 : 48)
                .padding(.trailing, centered ? 48 : 8)
        }
        .frame(height: 56)
        .padding(.horizontal, 8)
    }
}

/// Pattern B: back + 18pt bold title and optional 13pt subtitle, padding 12/16/20/8.
struct TitleHeader: View {
    let title: String
    var subtitle: String?
    var onBack: () -> Void = { Router.shared.pop() }

    var body: some View {
        HStack(spacing: 0) {
            BackButton(action: onBack)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.rubik(18, .bold)).foregroundColor(AC.black).fixedSize(horizontal: false, vertical: true)
                if let subtitle {
                    Text(subtitle).font(.rubik(13)).foregroundColor(AC.muted)
                }
            }
            .padding(.leading, 8)
            Spacer(minLength: 0)
        }
        .padding(.leading, 12).padding(.top, 16).padding(.trailing, 20).padding(.bottom, 8)
    }
}

// MARK: - Cards

extension View {
    /// androidx CardView: white, corner radius, elevation shadow.
    func card(radius: CGFloat, elevation: CGFloat, fill: Color = AC.white) -> some View {
        let (opacity, blur, y): (Double, CGFloat, CGFloat) = elevation >= 12 ? (0.16, 14, 8) : (elevation >= 3 ? (0.12, 4, 2) : (0.08, 2, 1))
        return background(RoundedRectangle(cornerRadius: radius).fill(fill).shadow(color: .black.opacity(opacity), radius: blur, x: 0, y: y))
    }

    /// `bg_recording_tile_card`: white, 14pt corners, 1pt #E0E0E0 stroke.
    func tileCard() -> some View {
        background(RoundedRectangle(cornerRadius: 14).fill(AC.white))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(AC.divider, lineWidth: 1))
    }
}

/// Monospace uuid + copy button ("Scenario id copied").
struct ScenarioIdRow: View {
    let uuid: String

    var body: some View {
        HStack(spacing: 6) {
            Text(uuid).font(.system(size: 11, design: .monospaced)).foregroundColor(AC.muted)
                .lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                UIPasteboard.general.string = uuid
                Toast.show("Scenario id copied")
            } label: {
                Image("ic_content_copy").resizable().renderingMode(.template).foregroundColor(AC.black)
                    .frame(width: 18, height: 18).frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Copy scenario id")
        }
    }
}

/// `item_case_home_card`: white, 20pt corners, elevation 16, green icon, chevron.
struct CaseHomeCard: View {
    let icon: String
    let title: String
    let subtitle: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Image(systemName: icon).font(.system(size: 22)).foregroundColor(AC.green).frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.rubik(16, .bold)).foregroundColor(AC.black)
                    Text(subtitle).font(.rubik(13)).foregroundColor(AC.muted).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image("ic_chevron_right").renderingMode(.template).foregroundColor(AC.gray400).frame(width: 20, height: 20)
            }
            .padding(20)
            .card(radius: 20, elevation: 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
    }
}

/// `item_core_case_card`: black top rule, reference, mono id, persona line + green "Change", grey bottom rule.
struct CaseRow: View {
    let item: CaseItem
    var referencePrefix = ""
    var showGenerateReport = false
    var generating = false
    let onTap: () -> Void
    let onChange: () -> Void
    var onGenerateReport: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(AC.black).frame(height: 1)
            VStack(alignment: .leading, spacing: 0) {
                Text(referencePrefix + (item.referenceId.isEmpty ? "(no reference id)" : item.referenceId))
                    .font(.rubik(14, .bold)).foregroundColor(AC.black)
                Text(item.applicationId).font(.system(size: 11, design: .monospaced)).foregroundColor(AC.muted).padding(.top, 3)
                HStack(spacing: 0) {
                    Text(item.personaLine).font(.rubik(12)).foregroundColor(AC.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Change", action: onChange).buttonStyle(TextButtonStyle(size: 12))
                }
                .padding(.top, 6)
                if showGenerateReport {
                    Button(action: onGenerateReport) {
                        HStack(spacing: 8) {
                            if generating { Spinner(size: 14) }
                            Text(generating ? "Generating report…" : "Generate report").font(.rubik(12, .medium))
                        }
                        .foregroundColor(item.reportGenerated || generating ? AC.black.opacity(0.38) : AC.green)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(AC.black.opacity(0.12), lineWidth: 1))
                    }
                    .buttonStyle(PressableStyle())
                    .disabled(item.reportGenerated || generating)
                    .padding(.top, 8)
                }
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
            Rectangle().fill(AC.divider).frame(height: 1)
        }
        .padding(.bottom, 10)
    }
}

/// Footer wordmark text.
struct FooterText: View {
    var body: some View {
        Text("ablecredit").font(.rubik(13)).foregroundColor(AC.gray400)
            .frame(maxWidth: .infinity).padding(.vertical, 20)
    }
}

// MARK: - Persona picker bottom sheet ("Update persona")

enum PersonaPicker {
    @MainActor
    static func show(personas: [String], current: String?, onSelected: @escaping (String) -> Void) {
        var id = UUID()
        id = Overlays.shared.present(.sheet) {
            PersonaSheet(personas: personas, current: current, close: { Overlays.shared.dismiss(id) }) { persona in
                Overlays.shared.dismiss(id)
                onSelected(persona)
            }
        }
    }
}

private struct PersonaSheet: View {
    let personas: [String]
    let current: String?
    let close: () -> Void
    let onSelected: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 2).fill(AC.divider).frame(width: 36, height: 4).padding(.top, 10)
            ZStack {
                HStack {
                    Button(action: close) {
                        Image("ic_close").renderingMode(.template).foregroundColor(AC.black).frame(width: 48, height: 48)
                    }
                    .buttonStyle(PressableStyle())
                    .padding(.leading, 4)
                    Spacer()
                }
                Text("Update persona").font(.rubik(18, .bold)).foregroundColor(AC.black)
            }
            .frame(height: 56)
            Rectangle().fill(AC.divider).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Pick the applicant persona for this case. It can only be changed until audio is recorded.")
                        .font(.rubik(14)).foregroundColor(AC.muted).fixedSize(horizontal: false, vertical: true)
                    SectionLabel("PERSONA")
                    ForEach(personas, id: \.self) { persona in
                        row(persona)
                    }
                }
                .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 24)
            }
            .frame(maxHeight: 460)
        }
        .background(RoundedCornerShape(radius: 20, corners: [.topLeft, .topRight]).fill(AC.white).ignoresSafeArea(edges: .bottom))
    }

    private func row(_ persona: String) -> some View {
        let isCurrent = current.map { $0.caseInsensitiveCompare(persona) == .orderedSame } ?? false
        return Button { onSelected(persona) } label: {
            HStack(spacing: 0) {
                Text(persona).font(.rubik(15)).foregroundColor(AC.black).frame(maxWidth: .infinity, alignment: .leading)
                if isCurrent {
                    Text("Current").font(.rubik(12, .bold)).foregroundColor(AC.black).padding(.trailing, 6)
                }
                Image(isCurrent ? "ic_check" : "ic_chevron_right").renderingMode(.template)
                    .foregroundColor(isCurrent ? AC.black : AC.muted).frame(width: 20, height: 20)
            }
            .padding(.leading, 16).padding(.trailing, 12)
            .frame(minHeight: 56)
            .background(RoundedRectangle(cornerRadius: 12).fill(isCurrent ? AC.navGreenSurface : AC.white))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(isCurrent ? AC.black : AC.divider, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .disabled(isCurrent)
        .padding(.bottom, 10)
    }
}

/// Rectangle with only some corners rounded.
struct RoundedCornerShape: Shape {
    var radius: CGFloat
    var corners: UIRectCorner

    func path(in rect: CGRect) -> Path {
        Path(UIBezierPath(roundedRect: rect, byRoundingCorners: corners,
                          cornerRadii: CGSize(width: radius, height: radius)).cgPath)
    }
}

// MARK: - Permission messages (PermissionResults)

enum PermissionText {
    /// "Microphone, Location permission denied. Allow it (in Settings if needed) and try again."
    static func denied(_ names: [String]) -> String {
        names.joined(separator: ", ") + " permission denied. Allow it (in Settings if needed) and try again."
    }

    static func names(_ error: AbleCreditPermissionError) -> [String] {
        error.missingPermissions.map { raw in
            let lower = raw.lowercased()
            if lower.contains("micro") || lower.contains("record") { return "Microphone" }
            if lower.contains("camera") { return "Camera" }
            if lower.contains("location") { return "Location" }
            return raw.components(separatedBy: ".").last ?? raw
        }
    }
}
