import AppKit
import SwiftUI

enum StripSizeScale {
    static let range = 60.0...140.0
    static let step = 5.0
    static let standard = 100.0

    static func normalized(_ value: Double) -> Double {
        guard value.isFinite else { return standard }
        return min(range.upperBound, max(range.lowerBound, (value / step).rounded() * step))
    }
}

struct StripSizeSlider: View {
    @Binding var percent: Double
    var editingChanged: (Bool) -> Void = { _ in }

    var body: some View {
        let value = (percent / 100).formatted(.percent.precision(.fractionLength(0)))
        HStack(spacing: 14) {
            Text("大小").fontWeight(.medium)
            Slider(value: $percent, in: StripSizeScale.range, step: StripSizeScale.step) {
                Text("Touch Bar 大小")
            } minimumValueLabel: {
                Text("小").foregroundStyle(.secondary)
            } maximumValueLabel: {
                Text("大").foregroundStyle(.secondary)
            } onEditingChanged: { editing in
                editingChanged(editing)
            }
            .labelsHidden()
            .accessibilityValue(value)
            Text(value)
                .monospacedDigit()
                .frame(width: 52, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }
}

func stripDimensions(_ frame: CGRect) -> String {
    let precision = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...1))
    return "\(Double(frame.width).formatted(precision)) × \(Double(frame.height).formatted(precision)) pt"
}

struct DockSizePreview: Equatable {
    enum Role {
        case interaction, shortcuts, combined

        var title: String {
            switch self {
            case .interaction: "交互区"
            case .shortcuts: "快捷区"
            case .combined: "交互与快捷"
            }
        }

        var color: Color {
            self == .shortcuts ? Color.primary.opacity(0.72) : .accentColor
        }
    }

    struct Window: Equatable {
        let role: Role
        let frame: CGRect
        var keys: [CGRect] = []
    }

    let screen: CGRect
    let dock: CGRect
    let windows: [Window]
}

struct DockZonePreferences: Codable, Equatable {
    static let marginRange = 0.0...48.0
    static let spacingRange = 0.0...12.0

    var percent = StripSizeScale.standard
    var placement = DockPlacement.Options()
    var buttonSpacing: Double = 0

    func normalized() -> Self {
        let defaults = Self()
        func clamp(_ value: Double, in range: ClosedRange<Double>, step: Double = 1,
                   fallback: Double) -> Double {
            guard value.isFinite else { return fallback }
            return min(range.upperBound, max(range.lowerBound, (value / step).rounded() * step))
        }
        var result = self
        result.percent = StripSizeScale.normalized(percent)
        result.placement.dockGap = clamp(placement.dockGap, in: Self.marginRange, fallback: defaults.placement.dockGap)
        result.placement.sideMargin = clamp(placement.sideMargin, in: Self.marginRange, fallback: defaults.placement.sideMargin)
        result.placement.bottomMargin = clamp(placement.bottomMargin, in: Self.marginRange, fallback: defaults.placement.bottomMargin)
        result.buttonSpacing = clamp(buttonSpacing, in: Self.spacingRange, fallback: defaults.buttonSpacing)
        return result
    }
}

@MainActor
final class DockSizeSettings: ObservableObject {
    private static let key = "dockZonePreferences"
    private static let sizeKey = "dockZoneSizePercent"

    @Published private(set) var preferences: DockZonePreferences
    @Published private(set) var preview: DockSizePreview?

    init() {
        let store = UserDefaults.standard
        if let data = store.data(forKey: Self.key),
           let stored = try? JSONDecoder().decode(DockZonePreferences.self, from: data) {
            preferences = stored.normalized()
        } else {
            var migrated = DockZonePreferences()
            if let size = store.object(forKey: Self.sizeKey) as? Double { migrated.percent = size }
            preferences = migrated.normalized()
        }
    }

    func setPreferences(_ value: DockZonePreferences) {
        let next = value.normalized()
        guard next != preferences else { return }
        preferences = next
        if let data = try? JSONEncoder().encode(next) {
            UserDefaults.standard.set(data, forKey: Self.key)
            UserDefaults.standard.set(next.percent, forKey: Self.sizeKey)
        }
    }

    func updatePreview(_ value: DockSizePreview) {
        if preview != value { preview = value }
    }

}

struct DockSizePanel: View {
    @ObservedObject var settings: DockSizeSettings
    var apply: (DockZonePreferences) -> Void
    var close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("布局预览").font(.headline)
                    Spacer()
                    Text("屏幕底部").font(.subheadline).foregroundStyle(.secondary)
                }
                DockSizeDiagram(preview: settings.preview)
                    .frame(height: 142)
                    .background {
                        RoundedRectangle(cornerRadius: 10)
                            .fill(Color(nsColor: .controlBackgroundColor))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(.secondary.opacity(0.22))
                    }
                HStack(spacing: 18) {
                    Label(settings.preview?.dock.height == 0 ? "Dock 已隐藏" : "Dock",
                          systemImage: "rectangle.dashed")
                        .foregroundStyle(.secondary)
                    ForEach(settings.preview?.windows ?? [], id: \.role) { window in
                        HStack(spacing: 5) {
                            Image(systemName: "rectangle")
                                .foregroundStyle(window.role.color)
                                .accessibilityHidden(true)
                            Text(window.role.title)
                            Text(stripDimensions(window.frame))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    Spacer(minLength: 0)
                }
                .font(.caption)
            }

            Divider()

            StripSizeSlider(percent: binding(\.percent))

            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 10) {
                GridRow {
                    Text("水平对齐").fontWeight(.medium)
                    Picker("水平对齐", selection: binding(\.placement.horizontal)) {
                        Text("自动").tag(DockHorizontalAlignment.automatic)
                        Text("靠 Dock").tag(DockHorizontalAlignment.nearDock)
                        Text("居中").tag(DockHorizontalAlignment.centered)
                        Text("靠屏幕外侧").tag(DockHorizontalAlignment.outerEdge)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                }
                GridRow {
                    Text("纵向对齐").fontWeight(.medium)
                    Picker("纵向对齐", selection: binding(\.placement.vertical)) {
                        Text("屏幕底边").tag(DockVerticalAlignment.screenBottom)
                        Text("Dock 底部").tag(DockVerticalAlignment.dockBottom)
                        Text("Dock 居中").tag(DockVerticalAlignment.dockCenter)
                        Text("Dock 顶部").tag(DockVerticalAlignment.dockTop)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .disabled(settings.preview?.windows.first?.role == .combined || settings.preview?.dock.height == 0)
                    .help("Dock 位于屏幕底部且未合并上移时生效")
                }
            }

            Divider()

            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 10) {
                GridRow {
                    distance("Dock 间距", \.placement.dockGap, in: DockZonePreferences.marginRange)
                    distance("屏幕侧边距", \.placement.sideMargin, in: DockZonePreferences.marginRange)
                }
                GridRow {
                    distance("底部偏移", \.placement.bottomMargin, in: DockZonePreferences.marginRange)
                    distance("按钮间距", \.buttonSpacing, in: DockZonePreferences.spacingRange)
                }
            }

            HStack {
                Button("恢复默认") { apply(DockZonePreferences()) }
                    .disabled(settings.preferences == DockZonePreferences())
                Spacer()
                Button("完成", action: close)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 588)
        .fixedSize(horizontal: true, vertical: true)
    }

    private func binding<Value>(_ path: WritableKeyPath<DockZonePreferences, Value>) -> Binding<Value> {
        Binding(
            get: { settings.preferences[keyPath: path] },
            set: { value in
                var next = settings.preferences
                next[keyPath: path] = value
                apply(next)
            }
        )
    }

    private func distance(_ title: String, _ path: WritableKeyPath<DockZonePreferences, Double>,
                          in range: ClosedRange<Double>) -> some View {
        let value = binding(path)
        return Stepper(value: value, in: range, step: 1) {
            HStack(spacing: 6) {
                Text(title)
                Spacer(minLength: 8)
                Text("\(Int(value.wrappedValue)) pt")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityLabel(title)
        .accessibilityValue("\(Int(value.wrappedValue)) pt")
        .frame(maxWidth: .infinity)
    }

}

private struct DockSizeDiagram: View {
    var preview: DockSizePreview?

    var body: some View {
        if let preview {
            Canvas { context, size in
                let margin: CGFloat = 14
                let screen = preview.screen
                let topWindow = preview.windows.map { $0.frame.maxY }.max() ?? screen.minY
                let dockTop = preview.dock.width > preview.dock.height ? preview.dock.maxY : screen.minY
                let scale = min(max(0, size.width - margin * 2) / max(1, screen.width),
                                max(0, size.height - margin * 2) / max(1, max(topWindow, dockTop) - screen.minY))
                let left = (size.width - screen.width * scale) / 2
                let bottom = size.height - margin

                func diagramRect(_ rect: CGRect) -> CGRect {
                    CGRect(x: left + (rect.minX - screen.minX) * scale,
                           y: bottom - (rect.maxY - screen.minY) * scale,
                           width: rect.width * scale, height: rect.height * scale)
                }

                let desktop = diagramRect(screen)
                let border = Path(roundedRect: desktop, cornerRadius: 6)
                var drawing = context
                drawing.clip(to: Path(CGRect(origin: .zero, size: size).insetBy(dx: 8, dy: 8)))
                drawing.stroke(border, with: .color(.secondary.opacity(0.38)), lineWidth: 1)

                if preview.dock.width > 0, preview.dock.height > 0 {
                    let dock = Path(roundedRect: diagramRect(preview.dock), cornerRadius: 5)
                    drawing.stroke(dock, with: .color(.secondary),
                                   style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [3, 3]))
                }
                for window in preview.windows {
                    let bounds = diagramRect(window.frame)
                    let wireframe = Path(roundedRect: bounds, cornerRadius: min(6, bounds.height / 3))
                    drawing.stroke(wireframe, with: .color(window.role.color), lineWidth: 1.5)
                    for key in window.keys {
                        let rect = diagramRect(key)
                        if rect.width >= 2 {
                            drawing.stroke(Path(roundedRect: rect, cornerRadius: 2),
                                           with: .color(window.role.color.opacity(0.45)), lineWidth: 0.8)
                        }
                    }
                }
            }
            .accessibilityHidden(true)
        } else {
            Text("正在读取 Dock 布局…")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
