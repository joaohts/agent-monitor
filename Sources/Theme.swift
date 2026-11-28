import SwiftUI

// MARK: - Theme: palette, type and the small shared pieces

extension Color {
    /// 0xRRGGBB in sRGB.
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

/// The redesign's look, dark only. Values come from `scratchpad/redesign-spec.md`
/// ("Look"); every new screen takes its colours and fonts from here.
enum Theme {
    // Surfaces
    static let ground      = Color(hex: 0x121214)   // window background
    static let deep        = Color(hex: 0x0B0B0C)   // behind floating things
    static let raised      = Color(hex: 0x1B1B1E)   // selected row, tiles, cards
    static let card        = Color(hex: 0x232327)   // bubbles, menus, popovers
    static let bar         = Color(hex: 0x2E2E33)   // confirmation bar
    static let hairline    = Color(hex: 0x2E2E33)   // dividers
    static let hairlineFloating = Color(hex: 0x3A3A40) // outlines of floating things
    static let outline     = Color(hex: 0x5A5A62)   // unselected chips, secondary buttons

    // Text
    static let text        = Color(hex: 0xECECEE)
    static let text2       = Color(hex: 0xB4B4BB)
    static let text3       = Color(hex: 0x94949C)

    // Accent
    static let accent      = Color(hex: 0xFF7A33)   // needs you, primary fill, focus outline
    static let accentSoft  = Color(hex: 0xFF9A66)   // accent-coloured text
    static let onAccent    = Color(hex: 0x2A0E00)   // text on accent fill
    static let chipOnFill  = Color(hex: 0x4A2A18)
    static let chipOnText  = Color(hex: 0xFFD2BA)

    // States
    static let running     = Color(hex: 0x3DDC84)
    static let idle        = Color(hex: 0x8AB4F8)
    static let needs       = Color(hex: 0xFF7A33)
    static let emptyRing   = Color(hex: 0x94949C)
    static let dimDot      = Color(hex: 0x5A5A62)

    // Charts
    static let chartOrange = Color(hex: 0xF2560B)
    static let chartGrey   = Color(hex: 0x8E8E97)

    // Radii: 12 for cards/tiles/banners, 8 for chips and inputs, full pill
    // for buttons and bubbles.
    static let radiusCard: CGFloat = 12
    static let radiusChip: CGFloat = 8

    /// System font for text.
    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        if let font = AppFont.font(size, weight) { return Font(font) }
        return .system(size: size, weight: weight)
    }

    /// System monospaced for identities, folders, window names, commands and
    /// shortcuts.
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

// MARK: State colours

extension DisplayState {
    /// Fill of the state dot.
    var color: Color {
        switch self {
        case .running:  return Theme.running
        case .needsYou: return Theme.needs
        case .idle:     return Theme.idle
        case .gray:     return Theme.dimDot
        case .empty:    return Theme.emptyRing
        }
    }

    /// Colour of the state word. Accent-coloured text uses the softer accent.
    var textColor: Color {
        switch self {
        case .running:  return Theme.running
        case .needsYou: return Theme.accentSoft
        case .idle:     return Theme.idle
        case .gray, .empty: return Theme.text3
        }
    }

    /// The state word in the roster, the tiles and the role card: as
    /// `textColor`, except that "Empty" is secondary text.
    var wordColor: Color { self == .empty ? Theme.text2 : textColor }
}

// MARK: Shared pieces

/// A state dot. An empty role is a hollow ring; everything else is filled.
struct StateDot: View {
    let state: DisplayState
    var size: CGFloat = 10

    var body: some View {
        Group {
            if state == .empty {
                Circle().strokeBorder(Theme.emptyRing, lineWidth: max(1.5, size / 4))
            } else {
                Circle().fill(state.color)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// State is always a dot plus a word, never colour alone.
struct StateLabel: View {
    let status: AgentStatus
    var dotSize: CGFloat = 8

    var body: some View {
        HStack(spacing: 8) {
            StateDot(state: status.displayState, size: dotSize)
            Text(status.stateWord)
                .font(Theme.font(12, .medium))
                .foregroundColor(status.displayState.textColor)
        }
    }
}

/// The outlined state chip of a role card: dot, word, hairline outline.
struct StateChip: View {
    let state: DisplayState
    let word: String

    init(status: AgentStatus) {
        self.state = status.displayState
        self.word = status.stateWord
    }

    init(state: DisplayState, word: String) {
        self.state = state
        self.word = word
    }

    var body: some View {
        HStack(spacing: 8) {
            StateDot(state: state, size: 8)
            Text(word)
                .font(Theme.font(13, .medium))
                .foregroundColor(state.wordColor)
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
            .strokeBorder(Theme.hairlineFloating, lineWidth: 1))
    }
}

/// A selectable chip / tab: filled when selected, outlined otherwise.
struct Chip: View {
    let title: String
    var selected: Bool = false

    var body: some View {
        Text(title)
            .font(Theme.font(13, .medium))
            .foregroundColor(selected ? Theme.chipOnText : Theme.text2)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                .fill(selected ? Theme.chipOnFill : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous)
                .strokeBorder(selected ? Color.clear : Theme.outline, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: Theme.radiusChip, style: .continuous))
    }
}

/// Full-pill buttons: accent fill for the one primary action, outline for
/// secondary ones, bare text for quiet ones (Cancel, links).
struct PillButtonStyle: ButtonStyle {
    /// `accentOutline` is the accent-outlined "Name this window".
    enum Kind { case filled, outline, accentOutline, quiet, link }
    var kind: Kind = .filled
    var height: CGFloat = 32
    var fontSize: CGFloat = 13
    /// Horizontal padding; nil is the kind's own.
    var padding: CGFloat? = nil

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.font(fontSize, .medium))
            .foregroundColor(foreground)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, padding ?? horizontalPadding)
            .frame(height: height)
            .background(RoundedRectangle(cornerRadius: height / 2, style: .circular)
                .fill(kind == .filled ? Theme.accent : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: height / 2, style: .circular)
                .strokeBorder(stroke, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: height / 2, style: .circular))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }

    private var stroke: Color {
        switch kind {
        case .outline:       return Theme.outline
        case .accentOutline: return Theme.accent
        case .filled, .quiet, .link: return .clear
        }
    }

    private var foreground: Color {
        switch kind {
        case .filled:         return Theme.onAccent
        case .outline, .accentOutline, .link: return Theme.accentSoft
        case .quiet:          return Theme.text2
        }
    }

    private var horizontalPadding: CGFloat {
        switch kind {
        case .filled:  return 16
        case .outline, .accentOutline: return 14
        case .quiet, .link: return 10
        }
    }
}

/// The redesign's switch: a 40×24 track, accent when on. `title` is what it
/// switches, drawn before or after the track, or (nil) by the caller.
struct ThemeSwitch: View {
    var title: String? = nil
    var titleFirst = true
    @Binding var isOn: Bool
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 10) {
                if let title, titleFirst { label(title) }
                Circle()
                    .fill(isOn ? Theme.onAccent : Theme.text2)
                    .frame(width: 18, height: 18)
                    .padding(3)
                    .frame(width: 40, height: 24, alignment: isOn ? .trailing : .leading)
                    .background(Capsule().fill(isOn ? Theme.accent : Theme.hairlineFloating))
                if let title, !titleFirst { label(title) }
            }
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.5)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title ?? "")
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }

    private func label(_ text: String) -> some View {
        Text(text).font(Theme.font(13)).foregroundColor(Theme.text2).fixedSize()
    }
}

/// Monospaced metadata line (machine · folder · harness …), tertiary colour.
struct MetaText: View {
    let text: String
    var size: CGFloat = 12
    var color: Color = Theme.text3

    init(_ text: String, size: CGFloat = 12, color: Color = Theme.text3) {
        self.text = text; self.size = size; self.color = color
    }

    var body: some View {
        Text(text)
            .font(Theme.mono(size))
            .foregroundColor(color)
            .lineLimit(1)
            .truncationMode(.middle)
    }
}

/// The small capital label over a section of a card or tile ("NOW", "ROLE").
struct SectionLabel: View {
    let text: String
    var size: CGFloat = 12

    init(_ text: String, size: CGFloat = 12) {
        self.text = text; self.size = size
    }

    var body: some View {
        Text(text)
            .font(Theme.font(size, .medium))
            .tracking(0.5)
            .foregroundColor(Theme.text2)
            .lineLimit(1)
            .frame(height: 16)
    }
}

extension View {
    /// Text set on a line of `line` points, as the mockups' `line-height`.
    func lineHeight(_ line: CGFloat, size: CGFloat) -> some View {
        let natural = size * 1.19
        return self.lineSpacing(max(0, line - natural))
            .padding(.vertical, max(0, (line - natural) / 2))
    }
}

// MARK: Icons (drawn, so they match the mockups' strokes)

/// A stroked icon drawn on the mockups' 24-point grid.
struct LineIcon: View {
    enum Kind { case settings, pencil, check, back, chevron }
    let kind: Kind
    var size: CGFloat = 22
    var lineWidth: CGFloat = 2
    var color: Color = Theme.text2

    var body: some View {
        Canvas { context, canvas in
            let k = canvas.width / 24
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * k, y: y * k) }
            var path = Path()
            switch kind {
            case .settings:
                path.move(to: p(4, 7)); path.addLine(to: p(13, 7))
                path.move(to: p(19, 7)); path.addLine(to: p(20, 7))
                path.move(to: p(4, 17)); path.addLine(to: p(5, 17))
                path.move(to: p(11, 17)); path.addLine(to: p(20, 17))
                path.addEllipse(in: CGRect(x: 13.5 * k, y: 4.5 * k, width: 5 * k, height: 5 * k))
                path.addEllipse(in: CGRect(x: 5.5 * k, y: 14.5 * k, width: 5 * k, height: 5 * k))
            case .pencil:
                path.move(to: p(4, 20)); path.addLine(to: p(8, 20)); path.addLine(to: p(19, 9))
                path.addLine(to: p(15, 5)); path.addLine(to: p(4, 16)); path.closeSubpath()
            case .check:
                path.move(to: p(5, 12.5)); path.addLine(to: p(9.5, 17)); path.addLine(to: p(19, 7.5))
            case .back:
                path.move(to: p(19, 12)); path.addLine(to: p(5, 12))
                path.move(to: p(11, 6)); path.addLine(to: p(5, 12)); path.addLine(to: p(11, 18))
            case .chevron:
                path.move(to: p(9, 6)); path.addLine(to: p(15, 12)); path.addLine(to: p(9, 18))
            }
            context.stroke(path, with: .color(color),
                           style: StrokeStyle(lineWidth: lineWidth * k, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The six-dot grip of a tile that can be dragged.
struct GripIcon: View {
    var body: some View {
        Canvas { context, _ in
            for x in [4.0, 10.0] {
                for y in [4.0, 9.0, 14.0] {
                    context.fill(Path(ellipseIn: CGRect(x: x - 1.6, y: y - 1.6, width: 3.2, height: 3.2)),
                                 with: .color(Theme.text3))
                }
            }
        }
        .frame(width: 14, height: 18)
        .accessibilityLabel("Drag to reorder")
    }
}

// MARK: - Inline markdown

/// Text taken from a role's own markdown files, with inline markup (bold,
/// italic, code, links) rendered instead of shown as raw asterisks and
/// backticks. Block structure is not interpreted; a line that does not parse
/// is shown as it is.
func inlineMarkdown(_ text: String) -> AttributedString {
    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
}

// MARK: - DM Sans

/// The app's typeface, the same as the phone app's: DM Sans, bundled as one
/// variable font (weight and optical size) and registered for this process
/// only. If the file is missing the theme falls back to the system font.
enum AppFont {
    static let family = "DM Sans"
    private static let weightAxis = 2003265652     // 'wght'
    private static let opticalAxis = 1869640570    // 'opsz', 9…40
    private static let lock = NSLock()
    private static var registered = false
    private static var cache: [String: NSFont] = [:]

    private static func register() {
        guard !registered else { return }
        registered = true
        guard let url = Bundle.main.url(forResource: "DMSans", withExtension: "ttf") else { return }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }

    private static func axisValue(_ weight: Font.Weight) -> CGFloat {
        switch weight {
        case .ultraLight: return 200
        case .thin:       return 100
        case .light:      return 300
        case .medium:     return 500
        case .semibold:   return 600
        case .bold:       return 700
        case .heavy:      return 800
        case .black:      return 900
        default:          return 400
        }
    }

    static func font(_ size: CGFloat, _ weight: Font.Weight) -> NSFont? {
        lock.lock(); defer { lock.unlock() }
        register()
        let wght = axisValue(weight)
        let key = "\(size)|\(wght)"
        if let hit = cache[key] { return hit }
        let descriptor = NSFontDescriptor(fontAttributes: [
            .family: family,
            .variation: [weightAxis: wght, opticalAxis: min(40, max(9, size))],
        ])
        guard let font = NSFont(descriptor: descriptor, size: size), font.familyName == family else { return nil }
        cache[key] = font
        return font
    }
}

// MARK: - Digits that do not jitter

/// A number that changes every second without moving its neighbours: the
/// text takes the width it would have if every digit were the widest one, so
/// its box changes only when the number of characters does. The value is
/// right-aligned inside that box.
struct SteadyDigits: View {
    let text: String
    let size: CGFloat
    var weight: Font.Weight = .regular
    var color: Color = Theme.text3

    var body: some View {
        let font = Theme.font(size, weight)
        let widest = AppFont.widestDigit(size, weight)
        let template = String(text.map { $0.isNumber ? widest : $0 })
        Text(template)
            .font(font)
            .lineLimit(1)
            .fixedSize()
            .hidden()
            .overlay(alignment: .trailing) {
                Text(text)
                    .font(font)
                    .foregroundColor(color)
                    .lineLimit(1)
                    .fixedSize()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
    }
}

extension AppFont {
    private static let digitLock = NSLock()
    private static var widest: [String: Character] = [:]

    /// The digit that is widest in the app font at this size and weight.
    static func widestDigit(_ size: CGFloat, _ weight: Font.Weight) -> Character {
        let nsFont = font(size, weight) ?? NSFont.systemFont(ofSize: size)
        let key = nsFont.fontName + "|\(size)"
        digitLock.lock(); defer { digitLock.unlock() }
        if let hit = widest[key] { return hit }
        var best: Character = "0"
        var bestWidth: CGFloat = 0
        for digit in "0123456789" {
            let width = (String(digit) as NSString).size(withAttributes: [.font: nsFont]).width
            if width > bestWidth { bestWidth = width; best = digit }
        }
        widest[key] = best
        return best
    }
}
