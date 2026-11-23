import AppKit

/// The four built-in wallpapers are shipped as graded artwork (2560×1707 HEIC, ~1.3 MB for
/// all eight files including the thumbnails). Loading is lazy and cached: only the wash the
/// user actually selected pulls its full-size image, the gallery only ever touches the
/// 640×400 thumbnails.
@MainActor
enum HarborWashAssets {
    private static var full: [BackgroundWash: NSImage] = [:]
    private static var thumbs: [BackgroundWash: NSImage] = [:]

    static func image(for wash: BackgroundWash, thumb: Bool = false) -> NSImage? {
        if thumb, let cached = thumbs[wash] { return cached }
        if !thumb, let cached = full[wash] { return cached }
        guard let url = url(for: wash, thumb: thumb),
              let image = NSImage(contentsOf: url) else { return nil }
        if thumb { thumbs[wash] = image } else { full[wash] = image }
        return image
    }

    /// True when the bundled artwork is available. `HarborWashArtwork` falls back to the
    /// procedural painting when it is not (a bare `swift build` binary has no bundle).
    static var isAvailable: Bool {
        BackgroundWash.allCases.allSatisfy { url(for: $0, thumb: false) != nil }
    }

    private static func url(for wash: BackgroundWash, thumb: Bool) -> URL? {
        let name = thumb ? wash.thumbnailName : wash.artworkName
        if let url = Bundle.main.url(forResource: name, withExtension: "heic",
                                     subdirectory: "Wallpapers") {
            return url
        }
        // Development: the executable runs outside the .app, so read the source assets.
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // BatteryHarbor
            .deletingLastPathComponent()   // Sources
            .deletingLastPathComponent()   // repository root
        let candidate = root.appendingPathComponent("Assets/Wallpapers/\(name).heic")
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }
}
