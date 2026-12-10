// The ScrollZone window: live mouse surface on the left, settings on the right.

import SwiftUI

enum LiveStatus: Equatable {
    case noMouse, idle
    case touching(x: Int, y: Int, inZone: Bool)
    case scrolling(x: Int, y: Int)
    case ignored(x: Int, y: Int)
}

final class Model: ObservableObject {
    @Published var enabled = Settings.enabled { didSet { Settings.enabled = enabled; onEnabledChange?() } }
    @Published var zone = Settings.zone
    @Published var startAtLogin = false
    @Published var blocked = 0
    @Published var trusted = false
    @Published var status = LiveStatus.idle
    @Published var battery: MouseBattery?
    /// Snapshots only: draw controls as in a key window.
    var forceActive = false

    var onEnabledChange: (() -> Void)?
    var setZone: (Zone) -> Void = { _ in }
    var toggleLogin: () -> Void = {}
    var openAccessibility: () -> Void = {}
    var quit: () -> Void = {}

    /// Assign only on change, so SwiftUI isn't re-rendered 20 times a second for nothing.
    func set<T: Equatable>(_ kp: ReferenceWritableKeyPath<Model, T>, _ v: T) {
        if self[keyPath: kp] != v { self[keyPath: kp] = v }
    }
}

struct SurfaceRepresentable: NSViewRepresentable {
    let view: SurfaceView
    func makeNSView(context: Context) -> SurfaceView { view }
    func updateNSView(_ nsView: SurfaceView, context: Context) {}
}

struct ContentView: View {
    @ObservedObject var model: Model
    let surface: SurfaceView

    var body: some View {
        HStack(spacing: 0) {
            ZStack(alignment: .top) {
                SurfaceRepresentable(view: surface)
                StatusChip(status: model.status, enabled: model.enabled)
                    .padding(.top, 6)
            }
            .padding(.top, 34)
            .padding(.bottom, 8)
            .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)

            SettingsPane(model: model)
                .frame(width: 420)
        }
        .ignoresSafeArea()
        .frame(width: 840, height: 700)
        .background(Color(nsColor: .windowBackgroundColor))
        .modifier(ForceActive(on: model.forceActive))
    }
}

/// Floating glass chip above the mouse: what the mouse is doing right now.
struct StatusChip: View {
    let status: LiveStatus
    let enabled: Bool

    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
                .contentTransition(.numericText())
        }
        .padding(.horizontal, 12)
        .frame(height: 28)
        .glassCapsule()
        .animation(.easeInOut(duration: 0.25), value: status)
    }

    private var text: String {
        switch status {
        case .noMouse: "No Magic Mouse found"
        case .idle: "Touch your mouse"
        case let .touching(x, y, inZone): "\(x)% from left · \(y)% from back\(inZone && enabled ? " · in zone" : "")"
        case let .scrolling(x, y): "Scrolling · \(x)% from left · \(y)% from back"
        case let .ignored(x, y): "Scroll ignored · \(x)% from left · \(y)% from back"
        }
    }

    private var color: Color {
        switch status {
        case .noMouse, .idle: .secondary
        case let .touching(_, _, inZone): inZone && enabled ? .red : .green
        case .scrolling: .green
        case .ignored: .red
        }
    }
}

struct SettingsPane: View {
    @ObservedObject var model: Model

    private let presets: [(String, Zone)] = [("Left half", .leftHalf), ("Left third", .leftThird), ("Right half", .rightHalf)]

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("ScrollZone").font(.title3.weight(.semibold))
                        Text("Ignores Magic Mouse scrolls in the red zone.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }

            if !model.trusted {
                Section {
                    Label("Needs Accessibility access", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.body.weight(.medium))
                    Text("Turn on ScrollZone in System Settings › Privacy & Security › Accessibility. If it's already on there, remove it with “–” and add it again.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button("Open Accessibility Settings") { model.openAccessibility() }
                        .buttonStyle(.pill(.primary, size: .small))
                }
            }

            Section {
                Toggle("Ignore scrolls in the red zone", isOn: $model.enabled)
                LabeledContent("Ignored since launch") {
                    Text("\(model.blocked) scroll\(model.blocked == 1 ? "" : "s")")
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .animation(.default, value: model.blocked)
                }
            }

            Section {
                HStack(spacing: 6) {
                    ForEach(presets, id: \.0) { title, zone in
                        Button(title) { model.setZone(zone) }
                            .buttonStyle(.pill(size: .small, selected: model.zone == zone))
                    }
                }
            } header: {
                Text("Zone")
            } footer: {
                Text("Drag the red zone's edges to resize it, drag inside it to move it, or drag anywhere else on the mouse to draw a new one.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Mouse") {
                if let b = model.battery {
                    LabeledContent(b.name) {
                        BatteryBar(percent: b.percent).frame(width: 170)
                    }
                } else {
                    Text("No Magic Mouse connected").foregroundStyle(.secondary)
                }
            }

            Section {
                Toggle("Start at login", isOn: Binding(get: { model.startAtLogin }, set: { _ in model.toggleLogin() }))
            } footer: {
                HStack(alignment: .firstTextBaseline) {
                    Text("Runs in the background, with no menu bar icon. Open ScrollZone again to show this window.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Quit") { model.quit() }
                        .buttonStyle(.pill(.quiet, size: .small))
                }
            }
        }
        .formStyle(.grouped)
        .padding(.top, 20)
    }
}

struct BatteryBar: View {
    let percent: Int

    private var color: Color { percent <= 10 ? .red : percent <= 20 ? .orange : .green }
    private var symbol: String {
        switch percent {
        case ..<13: "battery.0percent"
        case ..<38: "battery.25percent"
        case ..<63: "battery.50percent"
        case ..<88: "battery.75percent"
        default: "battery.100percent"
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .font(.system(size: 15))
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule().fill(color.gradient)
                        .frame(width: max(8, g.size.width * CGFloat(min(max(percent, 0), 100)) / 100))
                }
            }
            .frame(height: 8)
            Text("\(percent)%")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
        }
        .animation(.easeOut, value: percent)
    }
}

private struct ForceActive: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.environment(\.controlActiveState, .key) } else { content }
    }
}
