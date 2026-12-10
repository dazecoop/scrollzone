// Pill buttons and glass capsules, same as MacTP.

import SwiftUI

// MARK: - Liquid Glass buttons

/// Liquid Glass button style on macOS 26+, a bordered capsule before that.
/// ScrollZone's buttons: capsules, like the suggestion chips. One shape, three
/// weights, so a page reads as one family while the main action stands out.
///
/// - `.primary`: the page's main action. Accent fill.
/// - `.secondary`: everything else that's a button.
///   A soft fill that deepens on hover and press; `selected` (a toggle that's
///   on) tints it with the accent.
/// - `.quiet`: buttons in a bar or a line of text.
///   No fill until hovered.
///
/// Two sizes: `.regular` (28 pt, page actions) and `.small` (24 pt, chips and bars).
struct PillButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, quiet }
    enum Size { case regular, small }
    var kind: Kind = .secondary
    var size: Size = .regular
    var selected: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        PillBody(configuration: configuration, kind: kind, size: size, selected: selected)
    }

    private struct PillBody: View {
        let configuration: Configuration
        let kind: Kind
        let size: Size
        let selected: Bool
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.colorScheme) private var scheme
        @ViewState private var hovering: Bool = false

        var body: some View {
            configuration.label
                .labelStyle(PillLabel())
                .font(.system(size: size == .regular ? 13 : 12, weight: kind == .primary || selected ? .semibold : .medium))
                .foregroundStyle(foreground)
                .padding(.horizontal, size == .regular ? 12 : 10)
                .frame(minHeight: size == .regular ? 28 : 24)
                .background(fill, in: Capsule())
                .overlay(Capsule().strokeBorder(stroke, lineWidth: 1))
                .contentShape(Capsule())
                .opacity(isEnabled ? 1 : 0.45)
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .animation(.easeOut(duration: 0.12), value: hovering)
                .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
                .onHover { hovering = $0 && isEnabled }
        }

        private var foreground: AnyShapeStyle {
            switch kind {
            case .primary: AnyShapeStyle(Color.white)
            case .secondary, .quiet: selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary)
            }
        }

        private var fill: AnyShapeStyle {
            let pressed = configuration.isPressed
            switch kind {
            case .primary:
                return AnyShapeStyle(.tint.opacity(pressed ? 0.8 : hovering ? 0.92 : 1))
            case .secondary:
                if selected { return AnyShapeStyle(.tint.opacity(pressed ? 0.28 : hovering ? 0.22 : 0.16)) }
                return AnyShapeStyle(Color.primary.opacity(pressed ? 0.14 : hovering ? 0.1 : 0.06))
            case .quiet:
                if selected { return AnyShapeStyle(.tint.opacity(0.16)) }
                return AnyShapeStyle(Color.primary.opacity(pressed ? 0.12 : hovering ? 0.07 : 0))
            }
        }

        private var stroke: Color {
            switch kind {
            case .primary: .clear
            case .secondary: selected ? Color.accentColor.opacity(0.35) : Color.primary.opacity(scheme == .dark ? 0.06 : 0.08)
            case .quiet: .clear
            }
        }
    }

    /// Icon and title close together; the icon a touch smaller.
    private struct PillLabel: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 5) {
                configuration.icon.imageScale(.small)
                configuration.title
            }
        }
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    static var pill: PillButtonStyle { PillButtonStyle() }
    static func pill(_ kind: PillButtonStyle.Kind = .secondary, size: PillButtonStyle.Size = .regular,
                     selected: Bool = false) -> PillButtonStyle {
        PillButtonStyle(kind: kind, size: size, selected: selected)
    }
}

/// Glass capsule background (search fields, chips).
struct GlassCapsule: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: Capsule())
        } else {
            content.background(.quaternary.opacity(0.7), in: Capsule())
        }
    }
}

extension View {
    /// A page button: primary (prominent) or secondary. Kept as a name for
    /// the call sites; it's ScrollZone's pill style.
    func glassButton(prominent: Bool = false) -> some View {
        buttonStyle(.pill(prominent ? .primary : .secondary))
    }

    func glassCapsule() -> some View {
        modifier(GlassCapsule())
    }
}

/// `@State` as a plain property wrapper. In the macOS 27 SDK `@State` is also a
/// macro whose plugin ships only with Xcode, so with just the Command Line
/// Tools it fails to compile. A typealias always resolves to the wrapper type.
typealias ViewState<Value> = SwiftUI.State<Value>
