import SwiftUI

/// Colour tokens and type of the AbleCredit sample apps (same values as the Android Java sample).
enum AC {
    static let black = Color(hex: 0x000000)
    static let white = Color(hex: 0xFFFFFF)
    static let gray100 = Color(hex: 0xF5F5F5)
    static let gray200 = Color(hex: 0xE0E0E0)
    static let gray400 = Color(hex: 0xBDBDBD)
    static let gray600 = Color(hex: 0x757575)
    static let gray800 = Color(hex: 0x424242)
    static let fieldFill = Color(hex: 0xF5F5F5)
    static let divider = Color(hex: 0xE0E0E0)
    static let muted = Color(hex: 0x757575)
    static let accentDark = Color(hex: 0x333333)
    static let red = Color(hex: 0xCC0000)
    static let errorRed = Color(hex: 0xB3261E)
    static let outline = Color(hex: 0x79747E)
    static let onSurfaceVariant = Color(hex: 0x49454F)

    static let navGreen = Color(hex: 0x2E7D32)
    static let navGreenSurface = Color(hex: 0xE8F5E9)

    static let green = Color(hex: 0x78A22F)
    static let greenDark = Color(hex: 0x5C821F)
    static let greenTile = Color(hex: 0x8FBC4A)
    static let greenLight = Color(hex: 0xE8F0DA)
    static let scoreStart = Color(hex: 0xE6D97A)
    static let scoreEnd = Color(hex: 0x78A22F)
    static let micRed = Color(hex: 0xF0554A)
    static let micRedDark = Color(hex: 0xD6473D)
    static let amber = Color(hex: 0xD9A441)
    static let amberDark = Color(hex: 0xC4922F)
    static let cardMutedText = Color(hex: 0x8A8A8A)
    static let dialogHeaderStart = Color(hex: 0x2E7D32)
    static let dialogHeaderEnd = Color(hex: 0x1B5E20)

    /// `bg_sdk_dialog_header`: Android angle 135°, #000000 (bottom-right) → #333333 (top-left).
    static let darkHeaderGradient = LinearGradient(colors: [black, accentDark], startPoint: .bottomTrailing, endPoint: .topLeading)
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: alpha)
    }
}

extension Font {
    /// Rubik at an Android `sp` size (1 sp = 1 pt).
    static func rubik(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let name: String
        switch weight {
        case .light, .thin, .ultraLight: name = "Rubik-Light"
        case .medium: name = "Rubik-Medium"
        case .semibold: name = "Rubik-SemiBold"
        case .bold, .heavy, .black: name = "Rubik-Bold"
        default: name = "Rubik-Regular"
        }
        return .custom(name, fixedSize: size)
    }
}

extension Text {
    /// Android `letterSpacing` is in em; SwiftUI kerning is in points.
    func letterSpacing(_ em: CGFloat, size: CGFloat) -> Text {
        kerning(em * size)
    }

    /// `CaseFormSectionLabel`: 11sp bold #757575, letterSpacing 0.08, uppercase text.
    func sectionLabelStyle() -> some View {
        font(.rubik(11, .bold)).kerning(0.88).foregroundColor(AC.muted)
    }
}

/// `CaseFormSectionLabel` with its 24dp/10dp margins.
struct SectionLabel: View {
    let text: String
    var top: CGFloat = 24
    var bottom: CGFloat = 10

    init(_ text: String, top: CGFloat = 24, bottom: CGFloat = 10) {
        self.text = text
        self.top = top
        self.bottom = bottom
    }

    var body: some View {
        Text(text).sectionLabelStyle()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, top)
            .padding(.bottom, bottom)
    }
}

/// `Widget.Sdk_sample_java.FlatButton`: outlined, 1dp black stroke, square corners, black text.
struct FlatButtonStyle: ButtonStyle {
    var height: CGFloat = 48
    var fontSize: CGFloat = 14
    var fullWidth = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.rubik(fontSize, .medium))
            .foregroundColor(AC.black)
            .padding(.horizontal, 12)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: height)
            .background(configuration.isPressed ? AC.gray200 : AC.white)
            .overlay(Rectangle().stroke(AC.black, lineWidth: 1))
            .contentShape(Rectangle())
    }
}

/// `Widget.Sdk_sample_java.FlatButtonFilled`: black fill, white text, square corners.
struct FlatFilledButtonStyle: ButtonStyle {
    var height: CGFloat = 48
    var fontSize: CGFloat = 14
    var fullWidth = true
    var fill: Color = AC.black
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.rubik(fontSize, .medium))
            .foregroundColor(AC.white)
            .padding(.horizontal, 12)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: height)
            .background(isEnabled ? (configuration.isPressed ? fill.opacity(0.8) : fill) : AC.gray400)
            .contentShape(Rectangle())
    }
}

/// Material text button (dialog actions, "+ Add field", "Remove").
struct TextButtonStyle: ButtonStyle {
    var color: Color = AC.green
    var size: CGFloat = 14
    var weight: Font.Weight = .medium

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.rubik(size, weight))
            .foregroundColor(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 20).fill(configuration.isPressed ? color.opacity(0.12) : .clear))
            .contentShape(Rectangle())
    }
}

/// Removes the default highlight but keeps a light press state, like an Android ripple on cards.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}
