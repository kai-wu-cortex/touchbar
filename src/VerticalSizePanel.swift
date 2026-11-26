import AppKit
import SwiftUI

struct VerticalSizePreview: Equatable {
    let screen: CGRect
    let strip: CGRect
    let buttons: [CGRect]
    let expanded: Bool
    let notch: SideNotchContour?
}

@MainActor
final class VerticalSizePreviewState: ObservableObject {
    @Published private(set) var value: VerticalSizePreview?

    func update(_ preview: VerticalSizePreview) {
        if preview != value { value = preview }
    }
}

enum ButtonPlateMaterial: String, Codable {
    case dark
    case liquidGlass

    var title: String { self == .dark ? "原生深色" : "深色液态玻璃" }

    static var supportsGlass: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }
}

struct VerticalSizePreferences: Codable, Equatable {
    static let widthRange = 60.0...180.0
    static let buttonWidthRange = 65.0...180.0
    static let iconRange = 60.0...160.0
    static let spacingRange = 0.0...16.0
    static let paddingRange = 0.0...24.0

    var percent = StripSizeScale.standard
    var widthPercent = 100.0
    var buttonWidthPercent = 100.0
    var buttonMaterial = ButtonPlateMaterial.dark
    var iconPercent = 100.0
    var buttonSpacing = 0.0
    var horizontalPadding = 8.0
    var verticalPadding = 8.0
    var notchRadius = SideNotchContour.defaultRadius

    init() {}

    init(from decoder: Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        percent = try saved.decode(Double.self, forKey: .percent)
        widthPercent = try saved.decode(Double.self, forKey: .widthPercent)
        buttonWidthPercent = try saved.decodeIfPresent(Double.self, forKey: .buttonWidthPercent) ?? 100
        buttonMaterial = try saved.decodeIfPresent(ButtonPlateMaterial.self, forKey: .buttonMaterial) ?? .dark
        iconPercent = try saved.decode(Double.self, forKey: .iconPercent)
        buttonSpacing = try saved.decode(Double.self, forKey: .buttonSpacing)
        horizontalPadding = try saved.decode(Double.self, forKey: .horizontalPadding)
        verticalPadding = try saved.decode(Double.self, forKey: .verticalPadding)
        notchRadius = try saved.decodeIfPresent(Double.self, forKey: .notchRadius) ?? SideNotchContour.defaultRadius
    }

    var padding: CGSize { CGSize(width: horizontalPadding, height: verticalPadding) }

    func normalized() -> Self {
        let defaults = Self()
        func clamp(_ value: Double, to range: ClosedRange<Double>, step: Double = 1,
                   fallback: Double) -> Double {
            guard value.isFinite else { return fallback }
            return min(range.upperBound, max(range.lowerBound, (value / step).rounded() * step))
        }
        var result = self
        result.percent = StripSizeScale.normalized(percent)
        result.widthPercent = clamp(widthPercent, to: Self.widthRange, step: 5, fallback: defaults.widthPercent)
        result.buttonWidthPercent = clamp(buttonWidthPercent, to: Self.buttonWidthRange, step: 5,
                                          fallback: defaults.buttonWidthPercent)
        result.iconPercent = clamp(iconPercent, to: Self.iconRange, step: 5, fallback: defaults.iconPercent)
        result.buttonSpacing = clamp(buttonSpacing, to: Self.spacingRange, fallback: defaults.buttonSpacing)
        result.horizontalPadding = clamp(horizontalPadding, to: Self.paddingRange, fallback: defaults.horizontalPadding)
        result.verticalPadding = clamp(verticalPadding, to: Self.paddingRange, fallback: defaults.verticalPadding)
        result.notchRadius = clamp(notchRadius, to: SideNotchContour.radiusRange, fallback: defaults.notchRadius)
        return result
    }
}

@MainActor
final class VerticalSizeSettings: ObservableObject {
    private static let key = "verticalSizePreferences"
    private static let sizeKey = "verticalSizePercent"

    @Published private(set) var preferences: VerticalSizePreferences
    @Published private(set) var isExpanded = false
    let preview = VerticalSizePreviewState()

    init() {
        let store = UserDefaults.standard
        if let data = store.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(VerticalSizePreferences.self, from: data) {
            preferences = saved.normalized()
        } else {
            var migrated = VerticalSizePreferences()
            if let percent = store.object(forKey: Self.sizeKey) as? Double { migrated.percent = percent }
            preferences = migrated.normalized()
        }
    }

    func setPreferences(_ value: VerticalSizePreferences) {
        let next = value.normalized()
        guard next != preferences else { return }
        preferences = next
        if let data = try? JSONEncoder().encode(next) {
            UserDefaults.standard.set(data, forKey: Self.key)
            UserDefaults.standard.set(next.percent, forKey: Self.sizeKey)
        }
    }

    func updatePreview(_ value: VerticalSizePreview) {
        if isExpanded != value.expanded { isExpanded = value.expanded }
        preview.update(value)
    }
}

struct VerticalSizePanel: View {
    @ObservedObject var settings: VerticalSizeSettings
    let showsNotchRadius: Bool
    let apply: (VerticalSizePreferences) -> Void
    let editingChanged: (Bool) -> Void
    let close: () -> Void

    private var defaults: VerticalSizePreferences {
        var value = VerticalSizePreferences()
        if !showsNotchRadius { value.notchRadius = settings.preferences.notchRadius }
        return value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            VerticalLayoutPreview(state: settings.preview, showsNotch: showsNotchRadius)

            Divider()

            VStack(spacing: 10) {
                adjustment("整体大小", \.percent, in: StripSizeScale.range, step: StripSizeScale.step, unit: "%")
                adjustment("栏宽", \.widthPercent, in: VerticalSizePreferences.widthRange, step: 5, unit: "%")
                adjustment("按钮底板宽度", \.buttonWidthPercent, in: VerticalSizePreferences.buttonWidthRange,
                           step: 5, unit: "%")
                    .help("调整深色按钮的底板宽度，保留图标和文字的比例")
                adjustment("图标大小", \.iconPercent, in: VerticalSizePreferences.iconRange, step: 5, unit: "%")
                    .help("同步缩放按钮和图标，尺寸受栏宽限制")
                buttonMaterialPicker
            }

            Divider()

            VStack(spacing: 10) {
                adjustment("按钮间距", \.buttonSpacing, in: VerticalSizePreferences.spacingRange, unit: " pt")
                adjustment("左右内边距", \.horizontalPadding, in: VerticalSizePreferences.paddingRange, unit: " pt")
                adjustment("上下内边距", \.verticalPadding, in: VerticalSizePreferences.paddingRange, unit: " pt")
                if showsNotchRadius {
                    adjustment("刘海圆角", \.notchRadius, in: SideNotchContour.radiusRange, unit: " pt")
                        .help("调整刘海上下两端连接屏幕边缘的曲线。0 pt 为直角。")
                }
            }

            HStack {
                Button("恢复默认") { apply(defaults) }
                    .disabled(settings.preferences == defaults && !settings.isExpanded)
                Spacer()
                Button("完成", action: close)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
        .fixedSize(horizontal: true, vertical: true)
    }

    private var buttonMaterialPicker: some View {
        let value = Binding(get: { settings.preferences.buttonMaterial }, set: { material in
            var next = settings.preferences
            next.buttonMaterial = material
            apply(next)
        })
        return HStack(spacing: 14) {
            Text("按钮底板")
                .fontWeight(.medium)
                .frame(width: 86, alignment: .leading)
                .accessibilityHidden(true)
            Picker("按钮底板", selection: value) {
                Text(ButtonPlateMaterial.dark.title).tag(ButtonPlateMaterial.dark)
                Text(ButtonPlateMaterial.liquidGlass.title).tag(ButtonPlateMaterial.liquidGlass)
                    .disabled(!ButtonPlateMaterial.supportsGlass)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            Spacer(minLength: 52)
        }
    }

    private func adjustment(_ title: String, _ key: WritableKeyPath<VerticalSizePreferences, Double>,
                            in range: ClosedRange<Double>, step: Double = 1, unit: String) -> some View {
        let current = settings.preferences[keyPath: key]
        let text = "\(Int(current))\(unit)"
        let value = Binding(get: { settings.preferences[keyPath: key] }, set: { nextValue in
            var next = settings.preferences
            next[keyPath: key] = nextValue
            apply(next)
        })
        return HStack(spacing: 14) {
            Text(title)
                .fontWeight(.medium)
                .frame(width: 86, alignment: .leading)
                .accessibilityHidden(true)
            Slider(value: value, in: range, step: step, onEditingChanged: editingChanged)
                .accessibilityLabel(title)
                .accessibilityValue(text)
            Text(text)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }

}

private struct VerticalLayoutPreview: View {
    @ObservedObject var state: VerticalSizePreviewState
    let showsNotch: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("布局预览").font(.headline)
                Spacer()
                Text("当前屏幕").font(.subheadline).foregroundStyle(.secondary)
            }
            preview
                .frame(height: 190)
                .background {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color(nsColor: .controlBackgroundColor))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(.secondary.opacity(0.22))
                }
            HStack(spacing: 6) {
                Image(systemName: "rectangle.portrait")
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                Text(showsNotch ? "侧边刘海" : "竖向 Touch Bar")
                if let current = state.value {
                    Text(stripDimensions(current.strip))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private var preview: some View {
        if let current = state.value {
            Canvas { context, size in
                let world = current.screen
                let inset: CGFloat = 12
                let scale = max(0, min((size.width - inset * 2) / max(1, world.width),
                                       (size.height - inset * 2) / max(1, world.height)))
                let screen = CGRect(x: (size.width - world.width * scale) / 2,
                                    y: (size.height - world.height * scale) / 2,
                                    width: world.width * scale, height: world.height * scale)
                func mapped(_ rect: CGRect) -> CGRect {
                    CGRect(x: screen.minX + (rect.minX - world.minX) * scale,
                           y: screen.minY + (world.maxY - rect.maxY) * scale,
                           width: rect.width * scale, height: rect.height * scale)
                }
                let outline = Path(roundedRect: screen, cornerRadius: 6)
                context.stroke(outline, with: .color(.secondary.opacity(0.48)), lineWidth: 1)
                var drawing = context
                drawing.clip(to: outline)
                let strip = mapped(current.strip)
                let shape: Path
                if let notch = current.notch {
                    let original = notch.path(in: CGRect(origin: .zero, size: current.strip.size))
                    let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                                      tx: strip.minX, ty: strip.minY)
                    shape = Path(original).applying(transform)
                } else {
                    shape = Path(roundedRect: strip, cornerRadius: min(4, strip.width / 3))
                }
                drawing.stroke(shape, with: .color(.accentColor), lineWidth: 1.5)
                for button in current.buttons {
                    let rect = mapped(button)
                    if rect.width >= 2 && rect.height >= 1 {
                        drawing.stroke(Path(roundedRect: rect, cornerRadius: 1),
                                       with: .color(Color.accentColor.opacity(0.45)), lineWidth: 0.65)
                    }
                }
            }
            .accessibilityHidden(true)
        } else {
            Text("正在读取竖栏布局…")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
