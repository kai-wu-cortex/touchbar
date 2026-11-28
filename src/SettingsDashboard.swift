import AppKit
import SwiftUI

@MainActor
enum LabBrand {
    // Load once; sidebar refreshes must not repeatedly decode the icon file.
    static let icon: NSImage = {
        if let url = Bundle.main.url(forResource: "TouchBarLab", withExtension: "icns"),
           let image = NSImage(contentsOf: url) {
            image.isTemplate = false
            return image
        }
        return NSImage(named: NSImage.applicationIconName) ?? NSImage(size: NSSize(width: 32, height: 32))
    }()
}

enum DashboardSection: String, CaseIterable, Identifiable {
    case overview, layout, appearance, interaction, devices, about
    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: "总览"
        case .layout: "布局与尺寸"
        case .appearance: "外观"
        case .interaction: "刘海与交互"
        case .devices: "设备投送"
        case .about: "关于本软件"
        }
    }
    var symbol: String {
        switch self {
        case .overview: "rectangle.3.group"
        case .layout: "rectangle.split.2x2"
        case .appearance: "circle.lefthalf.filled"
        case .interaction: "cursorarrow.motionlines"
        case .devices: "cable.connector"
        case .about: "info.circle"
        }
    }
    var accent: Color {
        switch self {
        case .overview: Color(red: 0.80, green: 0.59, blue: 1)
        case .layout: Color(red: 0.40, green: 0.78, blue: 1)
        case .appearance: Color(red: 1, green: 0.62, blue: 0.83)
        case .interaction: Color(red: 1, green: 0.79, blue: 0.39)
        case .devices: Color(red: 0.37, green: 0.91, blue: 0.79)
        case .about: .blue
        }
    }
    var subtitle: String {
        switch self {
        case .overview: "让系统 Touch Bar，融入你的桌面。"
        case .layout: "选择摆放方式，把每一个按钮放在顺手的位置。"
        case .appearance: "让每一枚按钮，都融入你的桌面。"
        case .interaction: "让刘海在需要时出现，专注时安静退场。"
        case .devices: "通过 USB，把原生 Touch Bar 带到外接屏幕。"
        case .about: "为日常的小事，做顺手的工具。"
        }
    }
}

extension StripOrientation {
    static let dashboardLayouts: [Self] = [.horizontal, .vertical, .sideNotch, .dock, .dockZones, .passport]
    var dashboardTitle: String {
        switch self {
        case .horizontal: "横向悬浮"
        case .vertical: "竖向悬浮"
        case .sideNotch: "侧边刘海"
        case .dock: "Dock 两侧"
        case .dockZones: "左交互 · 右快捷"
        case .passport: "FoloToy 屏幕"
        }
    }
    var dashboardDetail: String {
        switch self {
        case .horizontal: "经典长条，自由摆放"
        case .vertical: "竖向排列，图标正向"
        case .sideNotch: "贴边融入，悬停展开"
        case .dock: "跟随 Dock 自动伸缩"
        case .dockZones: "内容与快捷操作分区"
        case .passport: "240 × 320 屏幕比例"
        }
    }
}

struct DashboardSnapshot: Equatable {
    var layout = StripOrientation.horizontal
    var background = StripBackground.black
    var material = ButtonPlateMaterial.dark
    var controls = WindowControls.hover
    var edge = SideNotchEdge.right
    var position: Double = 0.5
    var enabled = true
    var autoHidden = false
    var autoHide = true
    var overflow = true
    var connection = "正在连接"
    var permissionGranted = false
    var castActive = false
    var castStatus = "未开始投送"
    var ports: [String] = []
    var vertical = VerticalSizePreferences()
    var dock = DockZonePreferences()
    var screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    var screenName = "当前显示器"
    var dockFrame: CGRect = .zero
    var windows: [CGRect] = []
}

enum DashboardAction {
    case layout(StripOrientation), background(StripBackground), material(ButtonPlateMaterial)
    case controls(WindowControls), edge(SideNotchEdge), position(Double)
    case visible(Bool), autoHide(Bool), overflow(Bool)
    case vertical(VerticalSizePreferences), dock(DockZonePreferences)
    case previewMotion, toggleSize, reconnect, permission, refreshPorts, cast(String), stopCast
    case section(String)
}

@MainActor
final class DashboardState: ObservableObject {
    @Published private(set) var value = DashboardSnapshot()
    func update(_ next: DashboardSnapshot) { if next != value { value = next } }
}

struct SettingsDashboard: View {
    @ObservedObject var state: DashboardState
    let perform: (DashboardAction) -> Void
    @AppStorage("dashboardSection") private var selected = DashboardSection.overview.rawValue
    @State private var port = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var value: DashboardSnapshot { state.value }
    private var section: DashboardSection { DashboardSection(rawValue: selected) ?? .overview }

    var body: some View {
        NavigationSplitView {
            sidebar.navigationSplitViewColumnWidth(min: 200, ideal: 216, max: 250)
        } detail: {
            ScrollView {
                DashboardGlassGroup {
                VStack(alignment: .leading, spacing: 26) {
                    if section != .overview && section != .about { pageHeading }
                    switch section {
                    case .overview: overview
                    case .layout: layouts
                    case .appearance: appearance
                    case .interaction: interaction
                    case .devices: devices
                    case .about: AboutDashboard()
                    }
                }
                .frame(maxWidth: 900, alignment: .leading)
                .padding(.horizontal, 32).padding(.top, 36).padding(.bottom, 32)
                .frame(maxWidth: .infinity, alignment: .top)
                .id(section)
                .transition(.opacity)
                }
            }
            .scrollIndicators(.hidden)
            .background(Color.clear)
        }
        .navigationSplitViewStyle(.automatic)
        .modifier(DashboardWindowMaterial())
        .tint(DashboardPalette.accent)
        .accentColor(DashboardPalette.accent)
        .font(.system(size: 13))
        .frame(minWidth: 850, minHeight: 620)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: selected)
        .onChange(of: selected) { name in
            perform(.section(DashboardSection(rawValue: name)?.title ?? "总览"))
        }
        .onChange(of: value.ports) { ports in
            if !ports.contains(port) { port = ports.first ?? "" }
        }
        .onAppear { port = value.ports.first ?? "" }
    }

    private var pageHeading: some View {
        HStack(spacing: 15) {
            DashboardIcon(symbol: section.symbol, color: section.accent, size: 48)
            VStack(alignment: .leading, spacing: 7) {
                Text(section.title).font(.system(size: 29, weight: .bold))
                Text(section.subtitle).foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: LabBrand.icon)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 40, height: 40)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Touch Bar Lab").font(.system(size: 16, weight: .bold))
                    Text("桌面控制，随手可及").font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }.padding(.horizontal, 20).padding(.top, 28).padding(.bottom, 24)
            List(selection: Binding<String?>(get: { selected }, set: { if let name = $0 { selected = name } })) {
                Section("工作空间") {
                    ForEach(DashboardSection.allCases.filter { $0 != .about }) { item in
                        Label(item.title, systemImage: item.symbol)
                            .font(.body)
                            .fontWeight(selected == item.rawValue ? .semibold : .regular)
                            .padding(.vertical, 5)
                            .tag(item.rawValue)
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    Circle().fill(value.enabled ? Color.mint : .secondary).frame(width: 6, height: 6)
                    Text(value.enabled ? "Touch Bar 已开启" : "Touch Bar 已隐藏").font(.caption)
                }
                Text("更改即时生效 · 无需保存").font(.system(size: 10)).foregroundStyle(.secondary)
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 16)
            Button {
                selected = DashboardSection.about.rawValue
            } label: {
                Label("关于本软件", systemImage: "info.circle")
                    .font(.body.weight(selected == DashboardSection.about.rawValue ? .semibold : .regular))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .foregroundStyle(selected == DashboardSection.about.rawValue ? Color.accentColor : .primary)
                    .background(selected == DashboardSection.about.rawValue ? Color.accentColor.opacity(0.12) : .clear,
                                in: RoundedRectangle(cornerRadius: 9))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected == DashboardSection.about.rawValue ? .isSelected : [])
            .padding(.horizontal, 16).padding(.top, 12)
            Text("版本 \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—") · 构建 \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—")")
                .font(.system(size: 10)).foregroundStyle(.tertiary).padding(24)
        }
        .frame(maxHeight: .infinity)
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack {
                Text("你的 Touch Bar，随处可及。")
                    .font(.system(size: 29, weight: .bold)).tracking(-0.5)
                Spacer()
                Toggle("显示 Touch Bar", isOn: binding(\.enabled, DashboardAction.visible))
                    .labelsHidden().toggleStyle(.switch)
            }
            Text("把原生体验，放在最顺手的位置。")
                .font(.system(size: 15)).foregroundStyle(.secondary).padding(.top, -15)
            overviewHero
            HStack(spacing: 14) {
                overviewTile(.appearance, title: "桌面外观", value: value.background == .liquidGlass ? "液态玻璃" : value.background == .transparent ? "全透明" : "纯黑背景", detail: "背景与按钮材质")
                overviewTile(.interaction, title: "随需出现", value: value.autoHide && value.layout == .sideNotch ? "自动隐藏已开启" : "窗口与交互", detail: "圆角、位置与展开")
                overviewTile(.devices, title: "延伸到屏幕", value: value.castActive ? "正在投送" : "USB 投送", detail: value.castActive ? "管理当前连接" : "连接 FoloToy / Waveshare")
            }
            HStack(spacing: 10) {
                Image(systemName: value.permissionGranted ? "checkmark.shield.fill" : "exclamationmark.shield")
                    .foregroundStyle(value.permissionGranted ? Color.mint : .orange)
                VStack(alignment: .leading, spacing: 4) {
                    Text(value.permissionGranted ? "原生交互已就绪" : "允许输入，开始使用").fontWeight(.medium)
                    Text(value.permissionGranted ? "系统按钮、滑条与应用内容，保持原生操作。" : "授权后即可操作 Touch Bar 按钮和滑条。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if !value.permissionGranted { Button("检查权限") { perform(.permission) } }
            }.padding(.horizontal, 4)
        }
    }

    private var overviewHero: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Label("当前工作区", systemImage: "display").font(.system(size: 12, weight: .medium))
                Spacer()
                HStack(spacing: 6) {
                    Circle().fill(value.enabled ? Color.mint : .gray).frame(width: 5, height: 5)
                    Text(value.enabled ? (value.autoHidden ? "已自动收起" : "正在显示") : "已隐藏")
                }.font(.caption).foregroundStyle(.secondary)
            }
            DesktopLayoutPreview(value: value).frame(height: 170)
                .accessibilityLabel("\(value.layout.dashboardTitle)，按当前屏幕位置等比例显示")
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(value.layout.dashboardTitle).font(.system(size: 25, weight: .bold))
                    Text(value.layout.dashboardDetail).foregroundStyle(.secondary)
                }
                Spacer()
                Button { selected = DashboardSection.layout.rawValue } label: {
                    HStack(spacing: 9) {
                        Text("自定义布局")
                        Image(systemName: "arrow.up.right")
                    }.fontWeight(.semibold).padding(.horizontal, 16).padding(.vertical, 11)
                }.modifier(DashboardGlassButton(prominent: true))
            }
            HStack {
                Text(value.screenName)
                Spacer()
                Text("实时位置示意 · 非屏幕截图")
            }.font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .padding(24)
        .dashboardSurface()

    }

    private func overviewTile(_ destination: DashboardSection, title: String, value: String, detail: String) -> some View {
        Button { selected = destination.rawValue } label: {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    DashboardIcon(symbol: destination.symbol, color: destination.accent, size: 36)
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.caption).foregroundStyle(.secondary)
                    Text(value).font(.system(size: 15, weight: .semibold))
                    Text(detail).font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }.padding(17).frame(maxWidth: .infinity, alignment: .leading)
                .dashboardGlass(interactive: true)
                .contentShape(RoundedRectangle(cornerRadius: 16))
        }.buttonStyle(.plain)
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(value.screenName, systemImage: "display").font(.subheadline.weight(.medium))
                Spacer()
                Text(value.enabled ? (value.autoHidden ? "已收起" : "布局预览") : "已隐藏")
                    .font(.caption).foregroundStyle(.secondary)
            }
            DesktopLayoutPreview(value: value).frame(height: 205)
                .accessibilityLabel("\(value.layout.dashboardTitle)，按当前屏幕位置等比例显示")
            HStack(spacing: 16) {
                Label("Touch Bar", systemImage: "rectangle.fill").foregroundStyle(Color.accentColor)
                Label("Dock", systemImage: "rectangle.dashed").foregroundStyle(.secondary)
                Spacer()
                Text("位置示意 · 非屏幕截图").foregroundStyle(.secondary)
            }.font(.caption)
        }
        .padding(18)
        .dashboardSurface()
    }

    private var layouts: some View {
        Group {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(StripOrientation.dashboardLayouts, id: \.rawValue) { layout in
                    Button { perform(.layout(layout)) } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            LayoutGlyph(layout: layout).frame(height: 40)
                            HStack(spacing: 4) {
                                Text(layout.dashboardTitle).fontWeight(.semibold)
                                Spacer(minLength: 0)
                                if value.layout == layout { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
                            }
                            Text(layout.dashboardDetail).font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .dashboardGlass(interactive: true, selected: value.layout == layout, radius: 12)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityLabel(layout.dashboardTitle)
                        .accessibilityAddTraits(value.layout == layout ? .isSelected : [])
                }
            }
            preview
            if value.layout.usesVerticalStrip {
                group("大小与留白") {
                    verticalSlider("整体大小", \.percent, StripSizeScale.range, step: 5, unit: "%")
                    verticalSlider("栏宽", \.widthPercent, VerticalSizePreferences.widthRange, step: 5, unit: "%")
                    verticalSlider("按钮底板宽度", \.buttonWidthPercent, VerticalSizePreferences.buttonWidthRange, step: 5, unit: "%")
                    verticalSlider("图标大小", \.iconPercent, VerticalSizePreferences.iconRange, step: 5, unit: "%")
                    Divider()
                    verticalSlider("按钮间距", \.buttonSpacing, VerticalSizePreferences.spacingRange)
                    verticalSlider("左右内边距", \.horizontalPadding, VerticalSizePreferences.paddingRange)
                    verticalSlider("上下内边距", \.verticalPadding, VerticalSizePreferences.paddingRange)
                }
            } else if value.layout == .dockZones {
                group("大小与对齐") {
                    dockSlider("整体大小", \.percent, StripSizeScale.range, step: 5, unit: "%")
                    row("水平对齐") {
                        Picker("水平对齐", selection: dockBinding(\.placement.horizontal)) {
                            Text("自动").tag(DockHorizontalAlignment.automatic)
                            Text("靠 Dock").tag(DockHorizontalAlignment.nearDock)
                            Text("居中").tag(DockHorizontalAlignment.centered)
                            Text("靠屏幕外侧").tag(DockHorizontalAlignment.outerEdge)
                        }.labelsHidden().frame(width: 180)
                    }
                    row("纵向对齐") {
                        Picker("纵向对齐", selection: dockBinding(\.placement.vertical)) {
                            Text("屏幕底边").tag(DockVerticalAlignment.screenBottom)
                            Text("Dock 底部").tag(DockVerticalAlignment.dockBottom)
                            Text("Dock 居中").tag(DockVerticalAlignment.dockCenter)
                            Text("Dock 顶部").tag(DockVerticalAlignment.dockTop)
                        }.labelsHidden().frame(width: 180)
                    }
                    Divider()
                    dockSlider("Dock 间距", \.placement.dockGap, DockZonePreferences.marginRange)
                    dockSlider("屏幕侧边距", \.placement.sideMargin, DockZonePreferences.marginRange)
                    dockSlider("底部偏移", \.placement.bottomMargin, DockZonePreferences.marginRange)
                    dockSlider("按钮间距", \.buttonSpacing, DockZonePreferences.spacingRange)
                }
            } else {
                group("窗口大小") {
                    row(value.layout == .passport ? "FoloToy 屏幕比例" : "快速调整", detail: value.layout == .passport ? "保持 240 × 320 比例，USB 投送按设备协商适配。" : "在常规尺寸与较大尺寸之间切换。") {
                        if !value.layout.usesDock { Button("切换大小") { perform(.toggleSize) } }
                    }
                    if value.layout == .dock {
                        Text("Dock 两侧模式自动跟随可用空间。需要手动调节边距和对齐时，请选择「左交互 · 右快捷」。")
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private var appearance: some View {
        Group {
            group("窗口背景", caption: "应用于「\(value.layout.dashboardTitle)」，各布局沿用自己的外观设置。") {
                Picker("窗口背景", selection: binding(\.background, DashboardAction.background)) {
                    Text("液态玻璃").tag(StripBackground.liquidGlass)
                    Text("纯黑").tag(StripBackground.black)
                    Text("全透明").tag(StripBackground.transparent)
                }.pickerStyle(.segmented).labelsHidden().disabled(value.layout.backgroundKey == nil)
                Text(value.layout.backgroundKey == nil ? "FoloToy 屏幕保留原生画面，不应用桌面背景。" : "液态玻璃清透程度跟随系统；全透明会去掉外围底色。")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            group("按钮材质") {
                Picker("按钮材质", selection: binding(\.material, DashboardAction.material)) {
                    Text("原生深色").tag(ButtonPlateMaterial.dark)
                    Text("深色液态玻璃").tag(ButtonPlateMaterial.liquidGlass).disabled(!ButtonPlateMaterial.supportsGlass)
                }.pickerStyle(.segmented).labelsHidden()
                Text("保留系统图标、文字和触控行为，只改变按钮底板材质。")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            group("系统外观") {
                row("窗口外观", detail: "液态玻璃透出桌面背景，明暗与清透程度跟随系统。") { Text("跟随系统").foregroundStyle(.secondary) }
                Divider()
                row("辅助功能", detail: "尊重系统的减少动态效果、减少透明度与对比度设置。") { Image(systemName: "accessibility").foregroundStyle(.secondary) }
            }
        }
    }

    private var interaction: some View {
        Group {
            if value.layout == .sideNotch {
                group("侧边刘海") {
                    row("屏幕边缘") {
                        Picker("屏幕边缘", selection: binding(\.edge, DashboardAction.edge)) {
                            Text("左侧").tag(SideNotchEdge.left)
                            Text("右侧").tag(SideNotchEdge.right)
                        }.pickerStyle(.segmented).labelsHidden().frame(width: 180)
                    }
                    slider("上下位置", value: binding(\.position, DashboardAction.position), range: 0...1, step: 0.01,
                           text: "\(Int(value.position * 100))%")
                    verticalSlider("圆角过渡", \.notchRadius, SideNotchContour.radiusRange)
                    Divider()
                    row("自动隐藏", detail: "内容 10 秒未变化时收起，靠近边缘停留 0.5 秒展开。") {
                        Toggle("自动隐藏", isOn: binding(\.autoHide, DashboardAction.autoHide)).labelsHidden().toggleStyle(.switch)
                    }
                    row("灵动岛式形变", detail: "轮廓伸缩、内容渐显，展开时轻微回弹。") {
                        Button("演示展开") { perform(.previewMotion) }.modifier(DashboardGlassButton())
                    }
                }
            } else {
                group("侧边刘海") {
                    row("贴边，随需展开", detail: "启用侧边刘海后，可调整位置、圆角与自动隐藏。") {
                        Button("使用侧边刘海") { perform(.layout(.sideNotch)) }
                    }
                }
            }
            group("窗口交互") {
                row("红黄绿按钮") {
                    Picker("红黄绿按钮", selection: binding(\.controls, DashboardAction.controls)) {
                        Text("悬停时显示").tag(WindowControls.hover)
                        Text("始终显示").tag(WindowControls.always)
                        Text("隐藏").tag(WindowControls.hidden)
                    }.labelsHidden().frame(width: 180)
                }
                if value.layout == .dock {
                    Divider()
                    row("中段上移与合并", detail: "Dock 空间不足时，完整显示被遮挡的内容。") {
                        Toggle("中段上移与合并", isOn: binding(\.overflow, DashboardAction.overflow)).labelsHidden().toggleStyle(.switch)
                    }
                }
            }
            Text("按住刘海底部圆弧可上下拖动；悬浮 2 秒后显示圆弧把手。")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var devices: some View {
        Group {
            group("USB 投送") {
                row("连接状态", detail: value.castStatus) {
                    Image(systemName: value.castActive ? "cable.connector" : "cable.connector.slash")
                        .font(.title2).foregroundStyle(.secondary)
                }
                Divider()
                if value.castActive {
                    Button("停止投送") { perform(.stopCast) }
                } else if value.ports.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("未检测到兼容设备").font(.headline)
                        Text("用数据线连接设备，在设备上打开 TOUCH BAR，再刷新设备列表。")
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Button("刷新设备") { perform(.refreshPorts) }.modifier(DashboardGlassButton())
                    }.padding(.vertical, 8)
                } else {
                    Picker("设备", selection: $port) {
                        ForEach(value.ports, id: \.self) { path in
                            Text(URL(fileURLWithPath: path).lastPathComponent).tag(path)
                        }
                    }
                    HStack {
                        Button("开始投送") { perform(.cast(port)) }.modifier(DashboardGlassButton(prominent: true))
                            .disabled(!value.ports.contains(port))
                        Button("刷新设备") { perform(.refreshPorts) }.modifier(DashboardGlassButton())
                    }
                }
            }
            group("支持的屏幕") {
                row("FoloToy AI Passport", detail: "240 × 320 · 原生画面投送") { Image(systemName: "rectangle.portrait") }
                Divider()
                row("Waveshare 3.49 英寸", detail: "640 × 172 · 横屏布局与触控回传") { Image(systemName: "rectangle") }
            }
            group("Mac 连接") {
                row("原生 Touch Bar", detail: value.connection) {
                    Button("重新连接") { perform(.reconnect) }.modifier(DashboardGlassButton())
                }
            }
        }
    }

    private func binding<T>(_ key: KeyPath<DashboardSnapshot, T>, _ action: @escaping (T) -> DashboardAction) -> Binding<T> {
        Binding(get: { value[keyPath: key] }, set: { perform(action($0)) })
    }

    private func dockBinding<T>(_ key: WritableKeyPath<DockZonePreferences, T>) -> Binding<T> {
        Binding(get: { value.dock[keyPath: key] }, set: { next in
            var preferences = value.dock
            preferences[keyPath: key] = next
            perform(.dock(preferences))
        })
    }

    private func verticalSlider(_ title: String, _ key: WritableKeyPath<VerticalSizePreferences, Double>,
                                _ range: ClosedRange<Double>, step: Double = 1, unit: String = " pt") -> some View {
        slider(title, value: Binding(get: { value.vertical[keyPath: key] }, set: { next in
            var preferences = value.vertical
            preferences[keyPath: key] = next
            perform(.vertical(preferences))
        }), range: range, step: step, text: "\(Int(value.vertical[keyPath: key]))\(unit)")
    }

    private func dockSlider(_ title: String, _ key: WritableKeyPath<DockZonePreferences, Double>,
                            _ range: ClosedRange<Double>, step: Double = 1, unit: String = " pt") -> some View {
        slider(title, value: dockBinding(key), range: range, step: step, text: "\(Int(value.dock[keyPath: key]))\(unit)")
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, text: String) -> some View {
        HStack(spacing: 16) {
            Text(title).frame(width: 100, alignment: .leading)
            Slider(value: value, in: range, step: step) { Text(title) }.labelsHidden()
            Text(text).monospacedDigit().foregroundStyle(.secondary).frame(width: 60, alignment: .trailing)
        }.frame(minHeight: 32)
    }

    private func row<Content: View>(_ title: String, detail: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).fontWeight(.medium)
                if let detail { Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 8)
            content()
        }.frame(minHeight: 34)
    }

    private func group<Content: View>(_ title: String, caption: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            VStack(alignment: .leading, spacing: 14, content: content)
                .padding(18).frame(maxWidth: .infinity, alignment: .leading)
                .dashboardSurface()
            if let caption { Text(caption).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

private enum DashboardPalette {
    static let accent = Color.blue
}

// Keep NSHostingView as the window's root so SwiftUI owns the native
// macOS sidebar toolbar. The glass is a background, never a parent of hosting.
private struct DashboardWindowMaterial: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content
                .background(DashboardWindowGlass().ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true))
                .containerBackground(.clear, for: .window)
        } else {
            content.background(DashboardWindowGlass().ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true))
        }
    }
}

private struct DashboardWindowGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.tintColor = nil
            glass.cornerRadius = 0
            return glass
        }
        let material = NSVisualEffectView()
        material.material = .underWindowBackground
        material.blendingMode = .behindWindow
        material.state = .followsWindowActiveState
        return material
    }
    func updateNSView(_ view: NSView, context: Context) {}
}

// Keep neighbouring custom glass in one sampling container. The system sidebar
// owns its own material; content cards remain neutral to avoid glass-on-glass.
private struct DashboardGlassGroup<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 8) { content() }
        } else {
            content()
        }
    }
}

private struct DashboardSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        content
            .background(reduceTransparency ? Color(nsColor: .controlBackgroundColor) : Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(contrast == .increased ? 0.35 : 0.07)))
    }
}

private struct DashboardGlassSurface: ViewModifier {
    var interactive: Bool
    var selected: Bool
    var radius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26.0, *), !reduceTransparency {
            content
                .glassEffect(selected ? .regular.tint(DashboardPalette.accent.opacity(0.25)).interactive(interactive) : .regular.interactive(interactive),
                             in: .rect(cornerRadius: radius))
                .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(selected ? DashboardPalette.accent : .clear, lineWidth: 1.5))
        } else {
            content
                .background(reduceTransparency ? AnyShapeStyle(Color(nsColor: .controlBackgroundColor)) : AnyShapeStyle(.regularMaterial),
                            in: RoundedRectangle(cornerRadius: radius))
                .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(selected ? DashboardPalette.accent : .primary.opacity(contrast == .increased ? 0.4 : 0.12), lineWidth: selected ? 1.5 : 1))
        }
    }
}

struct DashboardGlassButton: ViewModifier {
    var prominent = false
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            if prominent { content.buttonStyle(.glassProminent) }
            else { content.buttonStyle(.glass) }
        } else {
            if prominent { content.buttonStyle(.borderedProminent) }
            else { content.buttonStyle(.bordered) }
        }
    }
}

extension View {
    func dashboardSurface() -> some View { modifier(DashboardSurface()) }
    func dashboardGlass(interactive: Bool = false, selected: Bool = false, radius: CGFloat = 16) -> some View {
        modifier(DashboardGlassSurface(interactive: interactive, selected: selected, radius: radius))
    }
}

private struct DashboardIcon: View {
    let symbol: String
    let color: Color
    let size: CGFloat
    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.47, weight: .medium))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: size * 0.29))
            .accessibilityHidden(true)
    }
}

private struct DesktopLayoutPreview: View {
    let value: DashboardSnapshot
    var body: some View {
        Canvas { context, size in
            let scale = min((size.width - 24) / max(1, value.screen.width), (size.height - 8) / max(1, value.screen.height))
            let display = CGRect(x: (size.width - value.screen.width * scale) / 2, y: 4,
                                 width: value.screen.width * scale, height: value.screen.height * scale)
            func map(_ rect: CGRect) -> CGRect {
                CGRect(x: display.minX + (rect.minX - value.screen.minX) * scale,
                       y: display.minY + (value.screen.maxY - rect.maxY) * scale,
                       width: max(2, rect.width * scale), height: max(2, rect.height * scale))
            }
            let outline = Path(roundedRect: display, cornerRadius: 9)
            context.fill(outline, with: .color(Color.primary.opacity(0.025)))
            context.stroke(outline, with: .color(.primary.opacity(0.25)), lineWidth: 1)
            var line = Path()
            line.move(to: CGPoint(x: display.minX, y: display.minY + 10))
            line.addLine(to: CGPoint(x: display.maxX, y: display.minY + 10))
            context.stroke(line, with: .color(.secondary.opacity(0.2)), lineWidth: 0.5)
            if value.dockFrame.height > 0, value.dockFrame.intersects(value.screen) {
                context.stroke(Path(roundedRect: map(value.dockFrame), cornerRadius: 3),
                               with: .color(.secondary), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            }
            for frame in value.windows where frame.intersects(value.screen) {
                let rect = map(frame)
                let shape = value.layout == .sideNotch
                    ? Path(SideNotchContour(edge: value.edge, radius: value.vertical.notchRadius * scale).path(in: rect))
                    : Path(roundedRect: rect, cornerRadius: 3)
                context.fill(shape, with: .color(Color.accentColor.opacity(value.autoHidden || !value.enabled ? 0.25 : 0.85)))
                context.stroke(shape, with: .color(Color.accentColor), lineWidth: 1)
            }
        }
    }
}

private struct LayoutGlyph: View {
    let layout: StripOrientation
    var body: some View {
        Canvas { context, size in
            let screen = CGRect(x: 0, y: 0, width: size.width, height: size.height)
            context.stroke(Path(roundedRect: screen.insetBy(dx: 1, dy: 1), cornerRadius: 5), with: .color(.secondary.opacity(0.3)))
            let w = size.width, h = size.height
            let bars: [CGRect]
            switch layout {
            case .horizontal: bars = [CGRect(x: w * 0.15, y: h * 0.65, width: w * 0.7, height: 5)]
            case .vertical: bars = [CGRect(x: w * 0.75, y: 7, width: 6, height: h - 14)]
            case .sideNotch: bars = [CGRect(x: w - 9, y: 8, width: 8, height: h - 16)]
            case .passport: bars = [CGRect(x: w / 2 - 10, y: 5, width: 20, height: h - 10)]
            case .dock, .dockZones:
                bars = [CGRect(x: 8, y: h - 10, width: w * 0.23, height: 5),
                        CGRect(x: w * 0.77 - 8, y: h - 10, width: w * 0.23, height: 5)]
                context.stroke(Path(roundedRect: CGRect(x: w * 0.34, y: h - 11, width: w * 0.32, height: 7), cornerRadius: 2),
                               with: .color(.secondary), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
            }
            for (index, rect) in bars.enumerated() {
                context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(layout == .dockZones && index == 1 ? .secondary : .accentColor))
            }
        }.accessibilityHidden(true)
    }
}
