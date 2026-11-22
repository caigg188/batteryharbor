import AppKit
import SwiftUI
import BatteryHarborCore

// MARK: - Color helpers

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }

    static func adaptive(light: UInt32, dark: UInt32, opacity: Double = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light, alpha: opacity)
        })
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: alpha)
    }
}

private struct HarborOnPhotoKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True while a custom photo is behind the window; page-level chrome switches to
    /// white ink so titles and section labels stay readable over the photo.
    var harborOnPhoto: Bool {
        get { self[HarborOnPhotoKey.self] }
        set { self[HarborOnPhotoKey.self] = newValue }
    }
}

// MARK: - Palette

/// One accent family. The accent itself is used for fills (bars, switches, selection);
/// `deep` / `light` are used for text so the same palette works on light and dark surfaces.
struct ThemePalette: Identifiable, Equatable {
    let id: String
    let name: String
    let caption: String
    let accent: Color
    let deep: Color
    let light: Color
    let soft: Color

    static func == (lhs: ThemePalette, rhs: ThemePalette) -> Bool { lhs.id == rhs.id }

    func textColor(for scheme: ColorScheme) -> Color {
        scheme == .dark ? light : deep
    }

    func tintedSurface(for scheme: ColorScheme) -> Color {
        scheme == .dark ? accent.opacity(0.20) : soft
    }

    /// Solid fill for controls that carry white text (sidebar selection, primary button).
    func selectionFill(for scheme: ColorScheme) -> Color {
        scheme == .dark ? deep : accent
    }

    func gradient(for scheme: ColorScheme) -> LinearGradient {
        LinearGradient(colors: [scheme == .dark ? accent.opacity(0.85) : accent,
                                scheme == .dark ? light : deep],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static func custom(hex: UInt32) -> ThemePalette {
        ThemePalette(id: "custom",
                     name: "自定义",
                     caption: String(format: "#%06X", hex),
                     accent: Color.adaptive(light: hex,
                                           dark: mix(hex, with: 0xFFFFFF, amount: 0.36)),
                     deep: Color(hex: mix(hex, with: 0x000000, amount: 0.24)),
                     light: Color(hex: mix(hex, with: 0xFFFFFF, amount: 0.36)),
                     soft: Color(hex: mix(hex, with: 0xFFFFFF, amount: 0.91)))
    }

    private static func mix(_ a: UInt32, with b: UInt32, amount: Double) -> UInt32 {
        func channel(_ shift: UInt32) -> UInt32 {
            let av = Double((a >> shift) & 0xFF)
            let bv = Double((b >> shift) & 0xFF)
            return UInt32((av + (bv - av) * amount).rounded())
        }
        return (channel(16) << 16) | (channel(8) << 8) | channel(0)
    }
}

/// Four BoardUI accents, defaulting to Harbor Blue. Low battery keeps amber, critical
/// keeps red, so the theme never hides a warning.
enum ThemePreset: String, CaseIterable, Identifiable {
    case harbor
    case lagoon
    case coral
    case iris

    var id: String { rawValue }

    var name: String {
        switch self {
        case .harbor: return "港湾蓝"
        case .lagoon: return "潟湖青"
        case .coral: return "珊瑚粉"
        case .iris: return "暮光紫"
        }
    }

    var caption: String {
        switch self {
        case .harbor: return "Harbor Blue"
        case .lagoon: return "Lagoon Cyan"
        case .coral: return "Coral Pink"
        case .iris: return "Iris"
        }
    }

    var palette: ThemePalette {
        switch self {
        case .harbor:
            return ThemePalette(id: rawValue, name: name, caption: caption,
                                accent: Color.adaptive(light: 0x437EF7, dark: 0x8DB2FF),
                                deep: Color(hex: 0x004DE9),
                                light: Color(hex: 0x8DB2FF), soft: Color(hex: 0xE9F0FF))
        case .lagoon:
            return ThemePalette(id: rawValue, name: name, caption: caption,
                                accent: Color.adaptive(light: 0x1BB4CE, dark: 0x72D9E7),
                                deep: Color(hex: 0x007E95),
                                light: Color(hex: 0x72D9E7), soft: Color(hex: 0xE4F8FB))
        case .coral:
            return ThemePalette(id: rawValue, name: name, caption: caption,
                                accent: Color.adaptive(light: 0xE34798, dark: 0xF59CC5),
                                deep: Color(hex: 0xC20064),
                                light: Color(hex: 0xF59CC5), soft: Color(hex: 0xFCE9F3))
        case .iris:
            return ThemePalette(id: rawValue, name: name, caption: caption,
                                accent: Color.adaptive(light: 0x8554F6, dark: 0xB7A5FF),
                                deep: Color(hex: 0x3E00CD),
                                light: Color(hex: 0xB7A5FF), soft: Color(hex: 0xF0EBFF))
        }
    }
}

extension Color {
    /// The accent is a moving target; these are semantic and never themed.
    static let harborGreen = Color.adaptive(light: 0x009040, dark: 0x55BA82)
    static let harborAmber = Color.adaptive(light: 0xFF9801, dark: 0xFFB340)
    /// A deeper amber for small warning text on light surfaces; the bright tier colour
    /// stays for numbers, rings and bars.
    static let harborAmberText = Color.adaptive(light: 0xC46A00, dark: 0xFFB340)
    static let harborRed = Color.adaptive(light: 0xCF0100, dark: 0xFF6B6B)
}

// MARK: - Layout / navigation

enum DeviceLayout: String, CaseIterable, Identifiable {
    case list
    case cards

    var id: String { rawValue }

    var title: String { self == .list ? "列表" : "卡片" }
    var detail: String { self == .list ? "每台设备一行" : "每台设备一张卡片" }
    var symbol: String { self == .list ? "list.bullet" : "square.grid.2x2" }
}

enum PanelDeviceScope: String, CaseIterable, Identifiable {
    case all
    case online

    var id: String { rawValue }

    var title: String {
        self == .all ? "全部设备" : "仅在线"
    }

    var detail: String {
        self == .all ? "离线设备也保留在列表里" : "列表只显示正在上报的设备"
    }
}

enum DeviceGrouping: String, CaseIterable, Identifiable {
    case connection
    case category

    var id: String { rawValue }

    var title: String {
        self == .connection ? "按连接方式" : "按设备类型"
    }

    var detail: String {
        self == .connection ? "2.4G、蓝牙、显示器" : "鼠标、键盘、耳机、手柄…"
    }

    var symbol: String {
        self == .connection ? "cable.connector" : "square.grid.2x2"
    }
}

/// Follow the system, or pin the whole app to one appearance.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var symbol: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    /// `nil` hands the decision back to macOS.
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

/// Built-in backgrounds for the main window. Four washes that sit behind the glass
/// cards and cost nothing to ship: no image assets, no disk copy.
enum BackgroundWash: String, CaseIterable, Identifiable {
    case dawn
    case deepSea
    case dune
    case polar

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dawn: return "晨雾"
        case .deepSea: return "深海"
        case .dune: return "沙丘"
        case .polar: return "极夜"
        }
    }

    /// Dark washes need white page ink; light ones keep the normal ink.
    var isDark: Bool {
        switch self {
        case .dawn, .dune: return false
        case .deepSea, .polar: return true
        }
    }

    var gradient: LinearGradient {
        switch self {
        case .dawn:
            return LinearGradient(colors: [Color(hex: 0xDCE6F2), Color(hex: 0xF3E7E1), Color(hex: 0xC9D6E8)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)
        case .deepSea:
            return LinearGradient(colors: [Color(hex: 0x0B2239), Color(hex: 0x14496B), Color(hex: 0x1F7A8C)],
                                  startPoint: .top, endPoint: .bottomTrailing)
        case .dune:
            return LinearGradient(colors: [Color(hex: 0xF2E3CE), Color(hex: 0xD9B48C), Color(hex: 0x8C6A4A)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)
        case .polar:
            return LinearGradient(colors: [Color(hex: 0x11142B), Color(hex: 0x2A2F63), Color(hex: 0x4B3F72)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    /// The palette-independent scrim drawn over the wash so cards stay readable.
    var scrim: Color {
        isDark ? .black.opacity(0.18) : .white.opacity(0.06)
    }
}

/// How the appearance page is laid out. `preview` puts a live window at the top,
/// `compact` is the System Settings-style row card for people who want less chrome.
enum AppearancePageStyle: String, CaseIterable, Identifiable {
    case preview
    case compact

    var id: String { rawValue }

    var title: String { self == .preview ? "预览优先" : "精简" }

    var detail: String {
        self == .preview ? "顶部一扇实时预览窗，下面分组设置" : "一行一项，密度更高"
    }

    var symbol: String { self == .preview ? "rectangle.inset.filled" : "list.bullet" }
}

enum MainSection: String, CaseIterable, Identifiable {
    case overview
    case devices
    case displays
    case appearance
    case general

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "概览"
        case .devices: return "全部设备"
        case .displays: return "显示器"
        case .appearance: return "外观与主题"
        case .general: return "通用设置"
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .devices: return "battery.75percent"
        case .displays: return "display"
        case .appearance: return "paintpalette"
        case .general: return "gearshape"
        }
    }

    var isPreference: Bool { self == .appearance || self == .general }
}

@MainActor
final class AppRouter: ObservableObject {
    @Published var section: MainSection
    /// Only meaningful while `section == .devices`; display groups use `.displays`.
    @Published var group: DeviceGroupKey?

    init(section: MainSection = .overview, group: DeviceGroupKey? = nil) {
        self.section = section
        self.group = group
    }
}

// MARK: - Appearance store

/// Theme + device layout, persisted independently from the battery engine.
@MainActor
final class AppearanceStore: ObservableObject {
    @Published private(set) var preset: ThemePreset
    @Published private(set) var customHex: UInt32?
    @Published var layout: DeviceLayout {
        didSet { persistLayout() }
    }
    @Published var grouping: DeviceGrouping {
        didSet { persistGrouping() }
    }
    @Published private(set) var revision = 0
    @Published private(set) var backgroundImage: NSImage?
    @Published private(set) var backgroundPath: String?
    @Published private(set) var wash: BackgroundWash?
    @Published private(set) var mode: AppearanceMode
    @Published var pageStyle: AppearancePageStyle {
        didSet { persistPageStyle() }
    }
    @Published var backgroundBlur: Double {
        didSet { persistBackground() }
    }
    @Published var backgroundDim: Double {
        didSet { persistBackground() }
    }

    private let persists: Bool

    var isCustom: Bool { customHex != nil }

    var palette: ThemePalette {
        if let customHex { return .custom(hex: customHex) }
        return preset.palette
    }

    var customColor: Color { palette.accent }

    init(preset: ThemePreset = .harbor, layout: DeviceLayout = .list,
         grouping: DeviceGrouping = .connection, customHex: UInt32? = nil,
         persist: Bool = true, previewBackground: NSImage? = nil,
         mode: AppearanceMode = .system, wash: BackgroundWash? = nil,
         pageStyle: AppearancePageStyle = .preview) {
        self.persists = persist
        self.preset = preset
        self.layout = layout
        self.grouping = grouping
        self.customHex = customHex
        self.mode = mode
        self.wash = wash
        self.pageStyle = pageStyle
        self.backgroundImage = nil
        self.backgroundPath = nil
        self.backgroundBlur = persist ? Preferences.backgroundBlur : 0
        self.backgroundDim = persist ? Preferences.backgroundDim : 0.30
        if let previewBackground {
            self.backgroundImage = previewBackground
        } else if persist, let path = Preferences.backgroundImagePath,
                  let image = NSImage(contentsOfFile: path) {
            self.backgroundImage = image
            self.backgroundPath = path
        }
    }

    convenience init(readingDefaults: Bool) {
        self.init(preset: ThemePreset(rawValue: Preferences.themePreset) ?? .harbor,
                  layout: DeviceLayout(rawValue: Preferences.deviceLayout) ?? .list,
                  grouping: DeviceGrouping(rawValue: Preferences.deviceGrouping) ?? .connection,
                  customHex: Preferences.themeCustomHex,
                  mode: AppearanceMode(rawValue: Preferences.appearanceMode) ?? .system,
                  wash: Preferences.backgroundWash.flatMap(BackgroundWash.init(rawValue:)),
                  pageStyle: AppearancePageStyle(rawValue: Preferences.appearancePageStyle) ?? .preview)
    }

    /// A photo wins over a built-in wash; the wash is the fallback that ships with the app.
    var hasBackground: Bool { backgroundImage != nil || wash != nil }

    /// True when the background is dark enough that page chrome has to switch to white ink.
    var needsLightInk: Bool {
        if backgroundImage != nil { return true }
        return wash?.isDark ?? false
    }

    func setMode(_ mode: AppearanceMode) {
        guard self.mode != mode else { return }
        self.mode = mode
        persistMode()
        AppearanceModeApplier.apply(mode)
    }

    func setWash(_ wash: BackgroundWash?) {
        guard self.wash != wash else { return }
        if wash != nil {
            // A wash and a photo are mutually exclusive: only one can be behind the window.
            clearBackground(animated: false)
        }
        withAnimation(HarborMotion.value) {
            self.wash = wash
        }
        persistWash()
    }

    func setPageStyle(_ style: AppearancePageStyle) {
        guard pageStyle != style else { return }
        withAnimation(HarborMotion.value) {
            pageStyle = style
        }
    }

    /// Switching to a photo drops the wash, so the window never shows both.
    private func clearWash() {
        guard wash != nil else { return }
        wash = nil
        persistWash()
    }

    func select(_ preset: ThemePreset) {
        guard self.preset != preset || customHex != nil else { return }
        withAnimation(HarborMotion.value) {
            self.preset = preset
            customHex = nil
            revision &+= 1
        }
        persistTheme()
    }

    func selectCustom(_ color: Color) {
        guard let hex = Self.hexValue(color) else { return }
        withAnimation(HarborMotion.value) {
            customHex = hex
            revision &+= 1
        }
        persistTheme()
    }

    func setLayout(_ layout: DeviceLayout) {
        guard self.layout != layout else { return }
        withAnimation(HarborMotion.selection) {
            self.layout = layout
        }
    }

    func setBackgroundImage(_ url: URL) {
        guard persists else { return }
        let manager = FileManager.default
        guard let support = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let folder = support.appendingPathComponent("BatteryHarbor", isDirectory: true)
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let ext = url.pathExtension.isEmpty ? "img" : url.pathExtension.lowercased()
        let destination = folder.appendingPathComponent("Background.\(ext)")
        if let existing = backgroundPath, isManagedBackground(existing) {
            try? manager.removeItem(atPath: existing)
        }
        do {
            try manager.copyItem(at: url, to: destination)
        } catch {
            return
        }
        guard let image = NSImage(contentsOf: destination) else {
            try? manager.removeItem(at: destination)
            return
        }
        clearWash()
        withAnimation(HarborMotion.value) {
            backgroundPath = destination.path
            backgroundImage = image
        }
        Preferences.backgroundImagePath = destination.path
    }

    func clearBackground(animated: Bool = true) {
        if let backgroundPath, isManagedBackground(backgroundPath) {
            try? FileManager.default.removeItem(atPath: backgroundPath)
        }
        if animated {
            withAnimation(HarborMotion.value) {
                backgroundPath = nil
                backgroundImage = nil
            }
        } else {
            backgroundPath = nil
            backgroundImage = nil
        }
        Preferences.backgroundImagePath = nil
    }

    /// One entry point for the "no background" tile in the gallery.
    func clearAnyBackground() {
        clearBackground()
        setWash(nil)
    }

    /// Only delete files this app copied into its own Application Support folder. A
    /// persisted path could otherwise point at a user document from an older version.
    private func isManagedBackground(_ path: String) -> Bool {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                                     in: .userDomainMask).first else { return false }
        return path.hasPrefix(support.appendingPathComponent("BatteryHarbor").path + "/")
    }

    func setBackgroundBlur(_ value: Double) {
        backgroundBlur = min(max(value, 0), 30)
    }

    func setBackgroundDim(_ value: Double) {
        backgroundDim = min(max(value, 0), 0.7)
    }

    func setGrouping(_ grouping: DeviceGrouping) {
        guard self.grouping != grouping else { return }
        withAnimation(HarborMotion.value) {
            self.grouping = grouping
        }
    }

    private func persistTheme() {
        guard persists else { return }
        Preferences.themePreset = preset.rawValue
        Preferences.themeCustomHex = customHex
    }

    private func persistLayout() {
        guard persists else { return }
        Preferences.deviceLayout = layout.rawValue
    }

    private func persistGrouping() {
        guard persists else { return }
        Preferences.deviceGrouping = grouping.rawValue
    }

    private func persistBackground() {
        guard persists else { return }
        Preferences.backgroundBlur = backgroundBlur
        Preferences.backgroundDim = backgroundDim
    }

    private func persistWash() {
        guard persists else { return }
        Preferences.backgroundWash = wash?.rawValue
    }

    private func persistMode() {
        guard persists else { return }
        Preferences.appearanceMode = mode.rawValue
    }

    private func persistPageStyle() {
        guard persists else { return }
        Preferences.appearancePageStyle = pageStyle.rawValue
    }

    private static func hexValue(_ color: Color) -> UInt32? {
        guard let srgb = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        let r = UInt32((srgb.redComponent * 255).rounded())
        let g = UInt32((srgb.greenComponent * 255).rounded())
        let b = UInt32((srgb.blueComponent * 255).rounded())
        return (r << 16) | (g << 8) | b
    }
}