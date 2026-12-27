import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// System, Light, and Dark themes for One VPN, matching the Apple Liquid Glass
/// palette (pearl/aqua for Light, true OLED obsidian/emerald-teal for Dark).
enum AppTheme: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum OnePalette {
    static let tealLight = Color(red: 0.03, green: 0.44, blue: 0.48)
    static let tealDark = Color(red: 0.25, green: 0.78, blue: 0.88)

    static var groupedBackground: Color {
        #if canImport(UIKit)
        return Color(uiColor: .systemGroupedBackground)
        #elseif canImport(AppKit)
        return Color(nsColor: .windowBackgroundColor)
        #else
        return Color.white
        #endif
    }

    static var secondaryCardBackground: Color {
        #if canImport(UIKit)
        return Color(uiColor: .secondarySystemGroupedBackground)
        #elseif canImport(AppKit)
        return Color(nsColor: .controlBackgroundColor)
        #else
        return Color.white
        #endif
    }

    static var tertiaryLabel: Color {
        #if canImport(UIKit)
        return Color(uiColor: .tertiaryLabel)
        #elseif canImport(AppKit)
        return Color(nsColor: .tertiaryLabelColor)
        #else
        return Color.secondary
        #endif
    }

    static func teal(for scheme: ColorScheme) -> Color {
        scheme == .dark ? tealDark : tealLight
    }

    /// Red for error text. The system red is too light to read at small sizes.
    static func danger(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 1.0, green: 0.50, blue: 0.47)
            : Color(red: 0.77, green: 0.09, blue: 0.05)
    }

    static func accentGreen(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.19, green: 0.82, blue: 0.35)
            : Color(red: 0.20, green: 0.78, blue: 0.35)
    }

    static func ambientGradient(for scheme: ColorScheme, state: ConnectionVisualState) -> LinearGradient {
        switch (scheme, state) {
        case (.light, .connected):
            return LinearGradient(
                colors: [
                    Color(red: 0.84, green: 0.96, blue: 0.94),
                    Color(red: 0.87, green: 0.95, blue: 0.98),
                    groupedBackground
                ],
                startPoint: .topLeading,
                endPoint: .bottom
            )
        case (.light, .connecting):
            return LinearGradient(
                colors: [
                    Color(red: 0.99, green: 0.94, blue: 0.85),
                    Color(red: 0.98, green: 0.96, blue: 0.92),
                    groupedBackground
                ],
                startPoint: .topLeading,
                endPoint: .bottom
            )
        case (.light, .disconnected):
            return LinearGradient(
                colors: [
                    Color(red: 0.91, green: 0.95, blue: 0.97),
                    Color(red: 0.92, green: 0.93, blue: 0.98),
                    groupedBackground
                ],
                startPoint: .topLeading,
                endPoint: .bottom
            )
        case (.dark, .connected):
            return LinearGradient(
                colors: [
                    Color(red: 0.02, green: 0.16, blue: 0.15),
                    Color(red: 0.02, green: 0.10, blue: 0.14),
                    Color.black
                ],
                startPoint: .topLeading,
                endPoint: .bottom
            )
        case (.dark, .connecting):
            return LinearGradient(
                colors: [
                    Color(red: 0.16, green: 0.10, blue: 0.03),
                    Color(red: 0.09, green: 0.06, blue: 0.03),
                    Color.black
                ],
                startPoint: .topLeading,
                endPoint: .bottom
            )
        case (.dark, .disconnected):
            return LinearGradient(
                colors: [
                    Color(red: 0.04, green: 0.09, blue: 0.12),
                    Color(red: 0.04, green: 0.05, blue: 0.10),
                    Color.black
                ],
                startPoint: .topLeading,
                endPoint: .bottom
            )
        @unknown default:
            return LinearGradient(
                colors: [
                    Color(red: 0.91, green: 0.95, blue: 0.97),
                    Color(red: 0.92, green: 0.93, blue: 0.98),
                    groupedBackground
                ],
                startPoint: .topLeading,
                endPoint: .bottom
            )
        }
    }
}

enum ConnectionVisualState {
    case disconnected
    case connecting
    case connected
}

/// Small gray "x" that takes an item off a list.
struct RemoveButton: View {
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                #if os(iOS)
                .frame(width: 44, height: 44, alignment: .trailing)
                #else
                .frame(width: 24, height: 24, alignment: .trailing)
                #endif
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help("Remove \(name)")
        .accessibilityLabel("Remove \(name)")
    }
}

private struct DangerText: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.foregroundStyle(OnePalette.danger(for: colorScheme))
    }
}

extension View {
    func dangerText() -> some View {
        modifier(DangerText())
    }

    /// Liquid Glass on iOS 26 / macOS 26 and later, frosted material with subtle
    /// specular rim highlight on earlier versions.
    @ViewBuilder
    func oneGlass<S: InsettableShape>(in shape: S) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, macOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: shape)
        } else {
            self.background(.regularMaterial, in: shape)
                .overlay(
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.45), .white.opacity(0.08)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.6
                    )
                )
                .shadow(color: .black.opacity(0.08), radius: 14, x: 0, y: 6)
        }
        #else
        self.background(.regularMaterial, in: shape)
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.45), .white.opacity(0.08)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.6
                )
            )
            .shadow(color: .black.opacity(0.08), radius: 14, x: 0, y: 6)
        #endif
    }
}
