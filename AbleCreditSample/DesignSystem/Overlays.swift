import SwiftUI
import UIKit

// MARK: - Toast (Android Toast: dark bubble near the bottom, above everything)

@MainActor
enum Toast {
    private static var window: UIWindow?
    private static var hideWork: DispatchWorkItem?

    /// SHORT ≈ 2 s, LONG ≈ 3.5 s.
    static func show(_ text: String, long: Bool = false) {
        guard !text.isEmpty else { return }
        let window = toastWindow()
        let host = UIHostingController(rootView: ToastBubble(text: text))
        host.view.backgroundColor = .clear
        window?.rootViewController = host
        window?.isHidden = false
        hideWork?.cancel()
        let work = DispatchWorkItem { window?.isHidden = true; window?.rootViewController = nil }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (long ? 3.5 : 2.0), execute: work)
    }

    private static func toastWindow() -> UIWindow? {
        if let window { return window }
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return nil }
        let window = PassthroughWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.backgroundColor = .clear
        window.isUserInteractionEnabled = false
        self.window = window
        return window
    }
}

private final class PassthroughWindow: UIWindow {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
}

private struct ToastBubble: View {
    let text: String
    @State private var visible = false

    var body: some View {
        VStack {
            Spacer()
            Text(text)
                .font(.rubik(14))
                .foregroundColor(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 22).fill(Color(hex: 0x323232)))
                .padding(.horizontal, 32)
                .padding(.bottom, 64)
                .opacity(visible ? 1 : 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { withAnimation(.easeOut(duration: 0.15)) { visible = true } }
    }
}

// MARK: - Dialogs and bottom sheets (in-app overlay host)

@MainActor
final class Overlays: ObservableObject {
    static let shared = Overlays()

    enum Kind { case dialog, sheet }

    struct Item: Identifiable {
        let id = UUID()
        let kind: Kind
        let cancelable: Bool
        let content: AnyView
        let onDismiss: (() -> Void)?
    }

    @Published private(set) var items: [Item] = []

    @discardableResult
    func present<V: View>(_ kind: Kind, cancelable: Bool = true, onDismiss: (() -> Void)? = nil,
                          @ViewBuilder _ content: () -> V) -> UUID {
        let item = Item(kind: kind, cancelable: cancelable, content: AnyView(content()), onDismiss: onDismiss)
        withAnimation(.easeOut(duration: 0.2)) { items.append(item) }
        return item.id
    }

    func dismiss(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        withAnimation(.easeIn(duration: 0.15)) { items.removeAll { $0.id == id } }
        item.onDismiss?()
    }

    func dismissTop() {
        if let top = items.last { dismiss(top.id) }
    }

    // MARK: Convenience dialogs (MaterialAlertDialogBuilder look)

    struct Action {
        let title: String
        let handler: () -> Void
        init(_ title: String, _ handler: @escaping () -> Void = {}) {
            self.title = title
            self.handler = handler
        }
    }

    /// Title, message, right-aligned green text buttons: negative then positive.
    func alert(title: String?, message: String?, positive: Action?, negative: Action? = nil,
               neutral: Action? = nil, cancelable: Bool = true) {
        var id = UUID()
        id = present(.dialog, cancelable: cancelable) {
            MaterialDialog(title: title) {
                if let message {
                    ScrollView {
                        Text(message).font(.rubik(14)).foregroundColor(AC.onSurfaceVariant)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxHeight: 420)
                    .padding(.horizontal, 24)
                }
            } buttons: {
                DialogButtons(neutral: neutral, negative: negative, positive: positive) { [weak self] in
                    self?.dismiss(id)
                }
            }
        }
    }

    /// `setItems` list dialog: title and tappable rows, no buttons.
    func list(title: String, items rows: [String], onSelect: @escaping (Int) -> Void) {
        var id = UUID()
        id = present(.dialog) {
            MaterialDialog(title: title) {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                            Button {
                                self.dismiss(id)
                                onSelect(index)
                            } label: {
                                Text(row).font(.rubik(16)).foregroundColor(AC.black)
                                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                                    .padding(.horizontal, 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(PressableStyle())
                        }
                    }
                }
                .frame(maxHeight: 420)
            } buttons: { EmptyView() }
        }
    }
}

/// Right-aligned M3 text buttons in #78A22F.
struct DialogButtons: View {
    var neutral: Overlays.Action?
    var negative: Overlays.Action?
    var positive: Overlays.Action?
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if let neutral { button(neutral) }
            Spacer()
            if let negative { button(negative) }
            if let positive { button(positive) }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 16)
    }

    private func button(_ action: Overlays.Action) -> some View {
        Button(action.title) {
            dismiss()
            action.handler()
        }
        .buttonStyle(TextButtonStyle())
    }
}

/// M3 dialog surface: white, 16pt corners, 24pt side insets.
struct MaterialDialog<Content: View, Buttons: View>: View {
    var title: String?
    @ViewBuilder let content: () -> Content
    @ViewBuilder let buttons: () -> Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                Text(title).font(.rubik(24)).foregroundColor(AC.black)
                    .padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 16)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Color.clear.frame(height: 0)
            }
            content()
            buttons()
        }
        .padding(.top, title == nil ? 0 : 0)
        .background(AC.white)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

/// Root modifier that renders presented dialogs and sheets above the screen.
struct OverlayHost: ViewModifier {
    @ObservedObject var overlays = Overlays.shared

    func body(content: Content) -> some View {
        ZStack {
            content
            ForEach(overlays.items) { item in
                ZStack(alignment: item.kind == .sheet ? .bottom : .center) {
                    Color.black.opacity(0.32)
                        .ignoresSafeArea()
                        .onTapGesture { if item.cancelable { overlays.dismiss(item.id) } }
                    switch item.kind {
                    case .dialog:
                        item.content
                            .padding(.horizontal, 24)
                            .padding(.vertical, 40)
                            .transition(.opacity.combined(with: .scale(scale: 0.95)))
                    case .sheet:
                        item.content
                            .frame(maxWidth: .infinity)
                            .transition(.move(edge: .bottom))
                    }
                }
                .zIndex(1)
            }
        }
    }
}

extension View {
    func overlayHost() -> some View { modifier(OverlayHost()) }
}
