import SwiftUI

/// M3 `OutlinedBox` TextInputLayout with a floating label (56pt, 4pt corners).
struct OutlinedTextField: View {
    let label: String
    @Binding var text: String
    var fill: Color = AC.white
    /// Colour behind the floating label (the surface around the box).
    var surface: Color = AC.white
    var focusColor: Color = AC.green
    var keyboard: UIKeyboardType = .default
    var capitalization: TextInputAutocapitalization = .sentences
    var autocorrect = true
    var helper: String?
    var error: String?
    var endIcon: Image?
    var endIconColor: Color = AC.muted
    var onEndIcon: (() -> Void)?
    var multiline = false
    var disabled = false

    @FocusState private var focused: Bool

    private var floating: Bool { focused || !text.isEmpty }
    private var strokeColor: Color { error != nil ? AC.errorRed : (focused ? focusColor : AC.outline) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .topLeading) {
                HStack(spacing: 8) {
                    Group {
                        if multiline {
                            TextField("", text: $text).lineLimit(5)
                        } else {
                            TextField("", text: $text)
                        }
                    }
                    .font(.rubik(16))
                    .foregroundColor(AC.black)
                    .keyboardType(keyboard)
                    .textInputAutocapitalization(capitalization)
                    .disableAutocorrection(!autocorrect)
                    .focused($focused)
                    .disabled(disabled)
                    if let endIcon {
                        Button { onEndIcon?() } label: {
                            endIcon.resizable().renderingMode(.template).foregroundColor(endIconColor).frame(width: 24, height: 24)
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 56)
                .background(RoundedRectangle(cornerRadius: 4).fill(fill))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(strokeColor, lineWidth: focused || error != nil ? 2 : 1))

                Text(label)
                    .font(.rubik(floating ? 12 : 16))
                    .foregroundColor(error != nil ? AC.errorRed : (focused ? focusColor : AC.onSurfaceVariant))
                    .padding(.horizontal, floating ? 4 : 0)
                    .background(floating ? surface : Color.clear)
                    .offset(x: floating ? 12 : 16, y: floating ? -8 : 18)
                    .allowsHitTesting(false)
                    .animation(.easeOut(duration: 0.15), value: floating)
            }
            .opacity(disabled ? 0.38 : 1)
            if let error {
                Text(error).font(.rubik(12)).foregroundColor(AC.errorRed).padding(.horizontal, 16)
            } else if let helper {
                Text(helper).font(.rubik(12)).foregroundColor(AC.onSurfaceVariant).padding(.horizontal, 16)
            }
        }
    }
}

/// M3 `ExposedDropdownMenu` (read-only, pick from the list).
struct DropdownField: View {
    let label: String
    @Binding var selection: String
    let options: [String]
    var fill: Color = AC.white
    var surface: Color = AC.white
    var iconColor: Color = AC.black
    var helper: String?
    var error: String?
    var disabled = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Menu {
                ForEach(options, id: \.self) { option in
                    Button(option) { selection = option }
                }
            } label: {
                ZStack(alignment: .topLeading) {
                    HStack {
                        Text(selection).font(.rubik(16)).foregroundColor(AC.black)
                        Spacer()
                        Image(systemName: "arrowtriangle.down.fill").font(.system(size: 9)).foregroundColor(iconColor)
                            .frame(width: 24, height: 24)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 56)
                    .background(RoundedRectangle(cornerRadius: 4).fill(fill))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(error != nil ? AC.errorRed : AC.outline, lineWidth: error != nil ? 2 : 1))
                    Text(label)
                        .font(.rubik(selection.isEmpty ? 16 : 12))
                        .foregroundColor(error != nil ? AC.errorRed : AC.onSurfaceVariant)
                        .padding(.horizontal, selection.isEmpty ? 0 : 4)
                        .background(selection.isEmpty ? Color.clear : surface)
                        .offset(x: selection.isEmpty ? 16 : 12, y: selection.isEmpty ? 18 : -8)
                }
                .contentShape(Rectangle())
            }
            .disabled(disabled || options.isEmpty)
            .opacity(disabled ? 0.38 : 1)
            if let error {
                Text(error).font(.rubik(12)).foregroundColor(AC.errorRed).padding(.horizontal, 16)
            } else if let helper {
                Text(helper).font(.rubik(12)).foregroundColor(AC.onSurfaceVariant).padding(.horizontal, 16)
            }
        }
    }
}

/// Outlined box with no floating label (labels sit above as separate text), as on Configure SDK.
struct BoxTextField: View {
    @Binding var text: String
    var keyboard: UIKeyboardType = .default
    var trailing: AnyView?
    var disabled = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            TextField("", text: $text)
                .font(.rubik(16))
                .foregroundColor(AC.black)
                .keyboardType(keyboard)
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
                .focused($focused)
                .disabled(disabled)
            if let trailing { trailing }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 48)
        .background(RoundedRectangle(cornerRadius: 4).fill(AC.white))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(focused ? AC.green : AC.outline, lineWidth: focused ? 2 : 1))
        .opacity(disabled ? 0.38 : 1)
    }
}

/// Indeterminate spinner in the theme colour.
struct Spinner: View {
    var size: CGFloat = 20
    var color: Color = AC.green

    var body: some View {
        ProgressView().progressViewStyle(.circular).tint(color)
            .scaleEffect(size / 20)
            .frame(width: size, height: size)
    }
}
