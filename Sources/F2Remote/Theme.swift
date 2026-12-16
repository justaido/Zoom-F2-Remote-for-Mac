import SwiftUI
import CoreText

/// Raw HUD palette: near-black ground, bone text, amber only for −12…−6 dB, safety orange only for REC and clipping.
enum Theme {
    static let ground = Color(hex: 0x0B0B0A)
    static let deep = Color(hex: 0x050504)
    static let bone = Color(hex: 0xE9E6DF)
    static let mid = Color(hex: 0xB9B5AB)
    static let dim = Color(hex: 0x9A968C)
    static let idle = Color(hex: 0x77736A)
    static let line = Color(hex: 0x2A2925)
    static let hair = Color(hex: 0x1C1B18)
    static let border = Color(hex: 0x3A3833)
    static let unlit = Color(hex: 0x1A1916)
    static let grid = Color(hex: 0x24231F)
    static let amber = Color(hex: 0xFFB000)
    static let orange = Color(hex: 0xFF4F00)
    /// Selection highlight (import list).
    static let select = Color(hex: 0x2F7BFF)
    static let ok = Color(hex: 0x30D158)
    static let alarm = Color(hex: 0xFF3B30)

    static func meterColor(_ dB: Double) -> Color { dB >= -6 ? orange : dB >= -12 ? amber : bone }

    /// Registers the bundled Obel Mono (SIL OFL). Falls back to the system monospaced font if missing.
    static func registerFonts() {
        let candidates = [
            Bundle.main.resourceURL?.appendingPathComponent("Fonts/ObelMono.ttf"),
            // `swift run` from the repo
            URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("Resources/Fonts/ObelMono.ttf"),
        ]
        for case let url? in candidates where FileManager.default.fileExists(atPath: url.path) {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            return
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
}

extension Font {
    static func obel(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom("Obel Mono", size: size).weight(weight)
    }
}

/// Small uppercase label used for every key.
struct Kicker: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased()).font(.obel(11)).tracking(1.3).foregroundStyle(Theme.dim)
    }
}

/// Sharp-cornered segmented option button.
struct Seg: View {
    let label: String
    let selected: Bool
    var enabled = true
    var minWidth: CGFloat = 0
    var height: CGFloat = 32
    var size: CGFloat = 12
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(label).font(.obel(size)).padding(.horizontal, height < 30 ? 8 : 12).frame(minWidth: minWidth, minHeight: height)
                .foregroundStyle(selected ? (enabled ? Theme.ground : Theme.bone) : (enabled ? Theme.mid : Theme.idle))
                .background(Rectangle().fill(selected ? (enabled ? Theme.bone : Theme.line) : Theme.ground))
                .overlay(Rectangle().stroke(selected ? (enabled ? Theme.bone : Theme.mid) : (enabled ? Theme.border : Theme.line), lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

/// Outlined action button.
struct HudButton: View {
    let label: String
    var color: Color = Theme.bone
    var filled = false
    var height: CGFloat = 34
    /// Show the pressed look (e.g. the action ran from a keyboard shortcut).
    var flash = false
    let action: () -> Void
    var body: some View {
        Button(action: action) { Text(label) }
            .buttonStyle(HudButtonStyle(color: color, filled: filled, height: height, flash: flash))
    }
}

/// Sharp HUD button. Fill stays inside the frame (no safe-area bleed):
/// hover lifts the fill one step, press fills with the line colour.
struct HudButtonStyle: ButtonStyle {
    var color: Color = Theme.bone
    var filled = false
    var height: CGFloat = 34
    var flash = false
    func makeBody(configuration: Configuration) -> some View { HudFace(configuration: configuration, color: color, filled: filled, height: height, flash: flash) }

    private struct HudFace: View {
        let configuration: Configuration
        let color: Color
        let filled: Bool
        let height: CGFloat
        let flash: Bool
        @Environment(\.isEnabled) private var enabled
        @State private var hover = false
        var body: some View {
            let pressed = configuration.isPressed || flash
            let fill: Color = pressed ? color : filled ? color : hover ? Theme.line : Theme.ground
            let text: Color = pressed || filled ? Theme.ground : (hover ? Theme.bone : color)
            configuration.label
                .font(.obel(12, .semibold)).tracking(1)
                .padding(.horizontal, 14).frame(height: height)
                .foregroundStyle(text)
                .background(Rectangle().fill(fill))
                .overlay(Rectangle().stroke(hover || pressed ? Theme.bone : color, lineWidth: 1))
                .opacity(enabled ? 1 : 0.4)
                .contentShape(Rectangle())
                .onHover { hover = $0 && enabled }
                .animation(.linear(duration: 0.08), value: hover)
        }
    }
}

struct HLine: View {
    var color = Theme.line
    var body: some View { Rectangle().fill(color).frame(height: 1) }
}
struct VLine: View {
    var color = Theme.line
    var body: some View { Rectangle().fill(color).frame(width: 1) }
}

/// A pending destructive action waiting for the user's OK.
struct ConfirmRequest: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let button: String
    let action: () -> Void
}

/// Dims the window and asks before a destructive action. Esc cancels, Return does not confirm.
struct ConfirmOverlay: ViewModifier {
    @Binding var request: ConfirmRequest?
    func body(content: Content) -> some View {
        content.overlay {
            if let r = request {
                ZStack {
                    Rectangle().fill(Color.black.opacity(0.72)).onTapGesture { request = nil }
                    VStack(alignment: .leading, spacing: 18) {
                        Text(r.title).font(.obel(15, .bold)).tracking(2).foregroundStyle(Theme.orange)
                        Text(r.message).font(.obel(13)).foregroundStyle(Theme.bone)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 12) {
                            Spacer()
                            HudButton(label: "CANCEL", color: Theme.mid, height: 38) { request = nil }
                                .keyboardShortcut(.cancelAction)
                            HudButton(label: r.button, color: Theme.orange, height: 38) {
                                let a = r.action
                                request = nil
                                a()
                            }
                        }
                    }
                    .padding(24)
                    .frame(width: 480)
                    .background(Rectangle().fill(Theme.ground))
                    .overlay(Rectangle().stroke(Theme.orange, lineWidth: 1))
                }
                .transition(.opacity)
            }
        }
        .animation(.linear(duration: 0.1), value: request?.id)
    }
}
