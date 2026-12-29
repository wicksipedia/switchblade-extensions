import AppKit
import ImageIO

struct Gif: Hashable, Sendable {
    let url: URL
    let title: String
}

enum TenorError: LocalizedError {
    case badStatus(Int)
    case notGif
    case tooLarge

    var errorDescription: String? {
        switch self {
        case .badStatus(let code): return "Tenor returned an error (HTTP \(code))."
        case .notGif: return "Tenor did not return a GIF."
        case .tooLarge: return "The GIF is too large to load."
        }
    }
}

enum Tenor {
    static let resultLimit = 24
    static let byteLimit = 12_000_000

    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: config)
    }()

    static func searchURL(for query: String) -> URL? {
        let words = query.lowercased()
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "’", with: "")
            .split { $0.isASCII && !$0.isLetter && !$0.isNumber }
        guard !words.isEmpty else { return nil }
        let slug = words.joined(separator: "-") + "-gifs"
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
        return slug.addingPercentEncoding(withAllowedCharacters: allowed)
            .flatMap { URL(string: "https://tenor.com/search/\($0)") }
    }

    static func search(_ query: String) async throws -> [Gif] {
        guard let url = searchURL(for: query) else { return [] }
        let html = String(decoding: try await fetch(url), as: UTF8.self)
        return Array(parse(html).prefix(resultLimit))
    }

    static func data(for gif: Gif) async throws -> Data {
        let data = try await fetch(gif.url)
        guard data.count <= byteLimit else { throw TenorError.tooLarge }
        guard frameCount(data) > 0 else { throw TenorError.notGif }
        return data
    }

    static func frameCount(_ data: Data) -> Int {
        guard data.starts(with: Data("GIF8".utf8)),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return 0 }
        return CGImageSourceGetCount(source)
    }

    static func parse(_ html: String) -> [Gif] {
        var seen = Set<URL>()
        return matches(#"<img\b[^>]*>"#, in: html).compactMap { tag in
            guard let source = attribute("src", in: tag),
                  let url = URL(string: source),
                  url.scheme == "https", url.host == "media.tenor.com",
                  url.pathExtension.lowercased() == "gif",
                  seen.insert(url).inserted else { return nil }
            let alt = attribute("alt", in: tag)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return Gif(url: url, title: alt.isEmpty ? "Untitled GIF" : alt)
        }
    }

    private static func fetch(_ url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw TenorError.badStatus(status) }
        return data
    }

    private static func matches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range(at: $0.numberOfRanges - 1), in: text).map { String(text[$0]) }
        }
    }

    private static func attribute(_ name: String, in tag: String) -> String? {
        matches("\\s\(name)=\"([^\"]*)\"", in: tag).first.map(decodeEntities)
    }

    private static func decodeEntities(_ text: String) -> String {
        var result = text
        for entity in Set(matches(#"&#(?:x[0-9a-f]+|[0-9]+);"#, in: text)) {
            let body = entity.dropFirst(2).dropLast().lowercased()
            let code = body.hasPrefix("x") ? UInt32(body.dropFirst(), radix: 16) : UInt32(body)
            if let scalar = code.flatMap(Unicode.Scalar.init) {
                result = result.replacingOccurrences(of: entity, with: String(Character(scalar)))
            }
        }
        for (entity, character) in [("&quot;", "\""), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&amp;", "&")] {
            result = result.replacingOccurrences(of: entity, with: character)
        }
        return result
    }
}

struct RGBA: Equatable, Sendable {
    let hex: UInt32
    var alpha: Double = 1

    var color: NSColor {
        func channel(_ shift: UInt32) -> CGFloat { CGFloat((hex >> shift) & 255) / 255 }
        return NSColor(srgbRed: channel(16), green: channel(8), blue: channel(0), alpha: alpha)
    }
}

/// The Switchblade settings that control how its panel looks.
struct SwitchbladeSettings: Equatable, Sendable {
    var appearance = "system"
    var accent = "sapphire"
    var preset = "dusk"
    var customGlass: Glass?

    private static let executable = URL(fileURLWithPath: "/Applications/Switchblade.app/Contents/MacOS/switchblade")
    private static let glassFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/switchblade/glass.tsv")

    static func load() async -> SwitchbladeSettings? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: read()) }
        }
    }

    private static func read() -> SwitchbladeSettings? {
        let process = Process()
        let output = Pipe()
        process.executableURL = executable
        process.arguments = ["config", "list"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let timeout = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 1, execute: timeout)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timeout.cancel()
        guard process.terminationStatus == 0, var settings = parse(data) else { return nil }
        if settings.preset.hasPrefix("custom") {
            settings.customGlass = (try? String(contentsOf: glassFile, encoding: .utf8)).flatMap(Glass.init(tsv:))
        }
        return settings
    }

    static func parse(_ data: Data) -> SwitchbladeSettings? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["ok"] as? Bool == true,
              let entries = root["data"] as? [[String: Any]] else { return nil }
        var settings = SwitchbladeSettings()
        for entry in entries {
            guard let value = entry["value"] as? String else { continue }
            switch entry["key"] as? String {
            case "appearance": settings.appearance = value
            case "accent": settings.accent = value
            case "glass.preset": settings.preset = value
            default: break
            }
        }
        return settings
    }
}

struct Glass: Equatable, Sendable {
    let fill: RGBA
    let tintAlpha: Double
    let rim: RGBA
    var frost = 1.0

    var isLight: Bool {
        func linear(_ shift: UInt32) -> Double {
            let value = Double((fill.hex >> shift) & 255) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.212639 * linear(16) + 0.715169 * linear(8) + 0.072192 * linear(0) > 0.5
    }

    private init(gray: UInt32, alpha: Double, tint: Double, rimGray: UInt32, rimAlpha: Double) {
        fill = RGBA(hex: gray * 0x010101, alpha: alpha)
        tintAlpha = tint
        rim = RGBA(hex: rimGray * 0x010101, alpha: rimAlpha)
    }

    // glass.tsv keeps a built-in preset in the theme of its last write, so it can be stale.
    // Keep these values in sync with Switchblade's built-in presets.
    static func builtIn(_ preset: String, light: Bool) -> Glass {
        switch (preset, light) {
        case ("mist", true): return Glass(gray: 230, alpha: 0.86, tint: 0.20, rimGray: 32, rimAlpha: 0.055)
        case ("obsidian", true): return Glass(gray: 238, alpha: 0.94, tint: 0.54, rimGray: 28, rimAlpha: 0.071)
        case ("carbon", true): return Glass(gray: 241, alpha: 0.96, tint: 0.66, rimGray: 36, rimAlpha: 0.050)
        case ("solid", true): return Glass(gray: 244, alpha: 0.98, tint: 0.90, rimGray: 40, rimAlpha: 0.044)
        case (_, true): return Glass(gray: 234, alpha: 0.92, tint: 0.40, rimGray: 32, rimAlpha: 0.060)
        case ("mist", false): return Glass(gray: 20, alpha: 0.36, tint: 0.22, rimGray: 242, rimAlpha: 0.055)
        case ("obsidian", false): return Glass(gray: 12, alpha: 0.86, tint: 0.58, rimGray: 248, rimAlpha: 0.077)
        case ("carbon", false): return Glass(gray: 10, alpha: 0.91, tint: 0.66, rimGray: 236, rimAlpha: 0.044)
        case ("solid", false): return Glass(gray: 10, alpha: 0.98, tint: 0.90, rimGray: 236, rimAlpha: 0.038)
        case (_, false): return Glass(gray: 14, alpha: 0.80, tint: 0.52, rimGray: 242, rimAlpha: 0.060)
        }
    }

    init?(tsv: String) {
        var values: [String: Double] = [:]
        for line in tsv.split(whereSeparator: \.isNewline) {
            let columns = line.split(separator: "\t")
            if columns.count == 2, let value = Double(columns[1]), value.isFinite { values[String(columns[0])] = value }
        }
        func hex(_ prefix: String) -> UInt32? {
            var result: UInt32 = 0
            for channel in ["r", "g", "b"] {
                guard let value = values["\(prefix)_\(channel)"] else { return nil }
                result = result << 8 | UInt32(min(max(value, 0), 255))
            }
            return result
        }
        func unit(_ key: String) -> Double? { values[key].map { min(max($0, 0), 1) } }
        guard let fillHex = hex("fill"), let rimHex = hex("rim"),
              let fillAlpha = unit("fill_alpha"), let tint = unit("native_tint"),
              let rimAlpha = unit("rim_alpha"), let backdrop = unit("backdrop_frost") else { return nil }
        fill = RGBA(hex: fillHex, alpha: fillAlpha)
        tintAlpha = tint
        rim = RGBA(hex: rimHex, alpha: rimAlpha)
        frost = 1 - pow(1 - min(1, backdrop / 0.75), 3)
    }
}

struct PickerTheme: Equatable, Sendable {
    let isLight: Bool
    let glass: Glass
    let title, quiet, faint, good, bad: RGBA
    let tile, selectedTile, divider: RGBA
    let selectionRing, caret, textSelection: RGBA

    init(settings: SwitchbladeSettings, systemIsLight: Bool) {
        let wantsLight = settings.appearance == "system" ? systemIsLight : settings.appearance == "light"
        glass = settings.customGlass ?? .builtIn(settings.preset, light: wantsLight)
        isLight = glass.isLight

        if isLight {
            title = RGBA(hex: 0x15191e)
            quiet = RGBA(hex: 0x4e5359)
            faint = RGBA(hex: 0x73787f)
            good = RGBA(hex: 0x1d6746)
            bad = RGBA(hex: 0x6e282b)
            tile = RGBA(hex: 0x090b0f, alpha: 0.05)
            selectedTile = RGBA(hex: 0x090b0f, alpha: 0.12)
            divider = RGBA(hex: 0x090b0f, alpha: 0.07)
        } else {
            title = RGBA(hex: 0xe5e8ec)
            quiet = RGBA(hex: 0xb5bbc2)
            faint = RGBA(hex: 0x848a90)
            good = RGBA(hex: 0x8de8b8)
            bad = RGBA(hex: 0xfc9382)
            tile = RGBA(hex: 0xf3f7fc, alpha: 0.06)
            selectedTile = RGBA(hex: 0xf3f7fc, alpha: 0.12)
            divider = RGBA(hex: 0xf7f9fb, alpha: 0.055)
        }

        switch (settings.accent, isLight) {
        case ("monochrome", true):
            selectionRing = RGBA(hex: 0x0c1015, alpha: 0.57)
            caret = RGBA(hex: 0x161a1f, alpha: 0.94)
            textSelection = RGBA(hex: 0x0a0e12, alpha: 0.10)
        case ("copper", true):
            selectionRing = RGBA(hex: 0x9c4000, alpha: 0.87)
            caret = RGBA(hex: 0xb04900, alpha: 0.95)
            textSelection = RGBA(hex: 0xa44200, alpha: 0.16)
        case ("teal", true):
            selectionRing = RGBA(hex: 0x006f50, alpha: 0.87)
            caret = RGBA(hex: 0x007e5c, alpha: 0.95)
            textSelection = RGBA(hex: 0x007454, alpha: 0.16)
        case (_, true):
            selectionRing = RGBA(hex: 0x0054c1, alpha: 0.93)
            caret = RGBA(hex: 0x0060da, alpha: 0.95)
            textSelection = RGBA(hex: 0x0060da, alpha: 0.18)
        case ("monochrome", false):
            selectionRing = RGBA(hex: 0xf1f4f8, alpha: 0.544)
            caret = RGBA(hex: 0xe6e8eb, alpha: 0.94)
            textSelection = RGBA(hex: 0xeff2f5, alpha: 0.15)
        case ("copper", false):
            selectionRing = RGBA(hex: 0xff933f, alpha: 0.935)
            caret = RGBA(hex: 0xfb912d, alpha: 0.95)
            textSelection = RGBA(hex: 0x9f4100, alpha: 0.36)
        case ("teal", false):
            selectionRing = RGBA(hex: 0x00ca96, alpha: 0.935)
            caret = RGBA(hex: 0x00cb91, alpha: 0.95)
            textSelection = RGBA(hex: 0x007253, alpha: 0.36)
        case (_, false):
            selectionRing = RGBA(hex: 0x5099ff, alpha: 0.986)
            caret = RGBA(hex: 0x2e89ff, alpha: 0.95)
            textSelection = RGBA(hex: 0x0057d1, alpha: 0.38)
        }
    }
}

final class LauncherWindow: NSWindow {
    var onCommandReturn: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        if isReturn, event.modifierFlags.contains(.command) {
            onCommandReturn?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

final class GifTile: NSView {
    let gif: Gif
    private(set) var data: Data?
    var onClick: (() -> Void)?
    var isSelected = false { didSet { updateColors() } }
    var theme: PickerTheme { didSet { updateColors() } }

    private let imageView = NSImageView()
    private let placeholder = NSTextField(labelWithString: "Loading…")

    init(gif: Gif, frame: NSRect, theme: PickerTheme) {
        self.gif = gif
        self.theme = theme
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true

        imageView.frame = bounds.insetBy(dx: 4, dy: 4)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.animates = true
        addSubview(imageView)

        placeholder.font = .systemFont(ofSize: 11)
        placeholder.alignment = .center
        placeholder.frame = NSRect(x: 4, y: bounds.midY - 8, width: bounds.width - 8, height: 16)
        addSubview(placeholder)

        toolTip = gif.title
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(gif.title)
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func show(_ data: Data) {
        self.data = data
        imageView.image = NSImage(data: data)
        placeholder.isHidden = true
    }

    func showLoadFailure() {
        placeholder.stringValue = "Preview unavailable"
    }

    private func updateColors() {
        layer?.backgroundColor = (isSelected ? theme.selectedTile : theme.tile).color.cgColor
        layer?.borderWidth = isSelected ? 2 : 0
        layer?.borderColor = theme.selectionRing.color.cgColor
        placeholder.textColor = theme.faint.color
        setAccessibilitySelected(isSelected)
    }

    // Take the click here, or the image view receives it.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClick?() }

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }
}

@MainActor
final class Picker: NSObject, NSApplicationDelegate, NSTextFieldDelegate {
    private enum State {
        case idle
        case searching
        case results
        case empty(String)
        case failed(String)
    }

    private static let size = NSSize(width: 750, height: 460)
    private static let columns = 4
    private static let padding: CGFloat = 12
    private static let gap: CGFloat = 8
    private static let tileHeight: CGFloat = 124

    private let window = LauncherWindow(
        contentRect: NSRect(origin: .zero, size: Picker.size),
        styleMask: .borderless, backing: .buffered, defer: false)
    private let field = NSTextField()
    private let spinner = NSProgressIndicator()
    private let scroll = NSScrollView()
    private let grid = FlippedView()
    private let intro = NSStackView()
    private let message = NSTextField(wrappingLabelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private let hints = NSTextField(labelWithString: "↑↓←→ Move    ↩ Copy GIF    ⌘↩ Copy link    esc Close")
    private let icon = NSImageView()
    private let frost = NSVisualEffectView()
    private let tint = NSView()
    private let fill = NSView()
    private let topLine = NSView()
    private let bottomLine = NSView()

    private var state = State.idle { didSet { render() } }
    private var tiles: [GifTile] = []
    private var selection = 0
    private var searchTask: Task<Void, Never>?
    private var isClosing = false
    private var settings = SwitchbladeSettings()
    private var theme = PickerTheme(settings: SwitchbladeSettings(), systemIsLight: false)
    private var statusColor: KeyPath<PickerTheme, RGBA> = \.quiet
    private var themeTask: Task<Void, Never>?
    private var appearanceObservation: NSKeyValueObservation?

    private var query: String { field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        buildWindow()
        state = .idle
        center()
        appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            DispatchQueue.main.async { self?.applyTheme() }
        }
        reloadTheme()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        reloadTheme()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        center()
        reloadTheme()
        return true
    }

    private func reloadTheme() {
        guard themeTask == nil else { return }
        themeTask = Task { [weak self] in
            let loaded = await SwitchbladeSettings.load()
            guard let self else { return }
            self.themeTask = nil
            if let loaded { self.settings = loaded }
            self.applyTheme()
            self.showWindow()
        }
    }

    private func showWindow() {
        guard !window.isVisible else { return }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window.makeFirstResponder(field)
        styleFieldEditor()
    }

    private func applyTheme() {
        let systemIsLight = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
        theme = PickerTheme(settings: settings, systemIsLight: systemIsLight)

        window.appearance = NSAppearance(named: theme.isLight ? .aqua : .darkAqua)
        frost.appearance = NSAppearance(named: theme.isLight ? .vibrantLight : .vibrantDark)
        frost.alphaValue = theme.glass.frost
        tint.layer?.backgroundColor = RGBA(hex: theme.glass.fill.hex, alpha: theme.glass.tintAlpha).color.cgColor
        fill.layer?.backgroundColor = theme.glass.fill.color.cgColor
        window.contentView?.layer?.borderColor = theme.glass.rim.color.cgColor
        for line in [topLine, bottomLine] { line.layer?.backgroundColor = theme.divider.color.cgColor }

        icon.contentTintColor = theme.quiet.color
        field.textColor = theme.title.color
        field.placeholderAttributedString = NSAttributedString(string: "Search GIFs", attributes: [
            .font: NSFont.systemFont(ofSize: 18.5), .foregroundColor: theme.faint.color,
        ])
        message.textColor = theme.quiet.color
        hints.textColor = theme.quiet.color
        status.textColor = theme[keyPath: statusColor].color
        tiles.forEach { $0.theme = theme }
        styleFieldEditor()
        window.invalidateShadow()
    }

    private func styleFieldEditor() {
        guard let editor = field.currentEditor() as? NSTextView else { return }
        editor.textColor = theme.title.color
        editor.insertionPointColor = theme.caret.color
        editor.selectedTextAttributes = [.backgroundColor: theme.textSelection.color]
    }

    func controlTextDidChange(_ notification: Notification) {
        startSearch(debounce: true)
    }

    private func startSearch(debounce: Bool) {
        searchTask?.cancel()
        let query = self.query
        guard !query.isEmpty else {
            showTiles([])
            state = .idle
            return
        }
        state = .searching
        searchTask = Task { [weak self] in
            if debounce { try? await Task.sleep(nanoseconds: 300_000_000) }
            guard !Task.isCancelled else { return }
            do {
                let gifs = try await Tenor.search(query)
                guard !Task.isCancelled, let self else { return }
                self.showTiles(gifs)
                self.state = gifs.isEmpty ? .empty(query) : .results
                await self.loadPreviews(self.tiles)
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.showTiles([])
                self.state = .failed(error.localizedDescription)
            }
        }
    }

    private func loadPreviews(_ tiles: [GifTile]) async {
        await withTaskGroup(of: (Int, Data?).self) { group in
            for (index, tile) in tiles.enumerated() {
                let gif = tile.gif
                group.addTask { (index, try? await Tenor.data(for: gif)) }
            }
            for await (index, data) in group {
                guard !Task.isCancelled else { return }
                if let data { tiles[index].show(data) } else { tiles[index].showLoadFailure() }
            }
        }
    }

    private func showTiles(_ gifs: [Gif]) {
        tiles.forEach { $0.removeFromSuperview() }
        let columns = CGFloat(Self.columns)
        let width = (Self.size.width - 2 * Self.padding - (columns - 1) * Self.gap) / columns
        tiles = gifs.enumerated().map { index, gif in
            let column = CGFloat(index % Self.columns)
            let row = CGFloat(index / Self.columns)
            let tile = GifTile(gif: gif, frame: NSRect(
                x: Self.padding + column * (width + Self.gap),
                y: Self.padding + row * (Self.tileHeight + Self.gap),
                width: width, height: Self.tileHeight), theme: theme)
            tile.onClick = { [weak self] in
                guard let self, case .results = self.state else { return }
                self.select(index)
                self.copyData()
            }
            grid.addSubview(tile)
            return tile
        }
        let bottom = tiles.last.map { $0.frame.maxY + Self.padding } ?? 0
        grid.setFrameSize(NSSize(width: Self.size.width, height: bottom))
        grid.scroll(.zero)
        selection = 0
        tiles.first?.isSelected = true
    }

    private func select(_ index: Int) {
        guard tiles.indices.contains(index) else { return }
        tiles[selection].isSelected = false
        selection = index
        tiles[index].isSelected = true
        grid.scrollToVisible(tiles[index].frame.insetBy(dx: 0, dy: -Self.padding))
        if case .results = state { render() }
    }

    private func moveVertically(_ step: Int) {
        let target = selection + step * Self.columns
        let isLastRow = selection / Self.columns == (tiles.count - 1) / Self.columns
        if step > 0, target >= tiles.count, !isLastRow {
            select(tiles.count - 1)
        } else {
            select(target)
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)):
            NSApp.terminate(nil)
        case #selector(NSResponder.insertNewline(_:)):
            if case .failed = state {
                startSearch(debounce: false)
            } else {
                copyData()
            }
        case #selector(NSResponder.moveUp(_:)):
            moveVertically(-1)
        case #selector(NSResponder.moveDown(_:)):
            moveVertically(1)
        case #selector(NSResponder.moveLeft(_:)) where !tiles.isEmpty:
            select(selection - 1)
        case #selector(NSResponder.moveRight(_:)) where !tiles.isEmpty:
            select(selection + 1)
        default:
            return false
        }
        return true
    }

    private func currentTile() -> GifTile? {
        guard case .results = state else { return nil }
        return tiles[selection]
    }

    private func copyLink(of gif: Gif) {
        copy(confirmation: "Copied GIF link") { $0.setString(gif.url.absoluteString, forType: .string) }
    }

    private func copyData() {
        guard let tile = currentTile() else { return }
        guard let data = tile.data else {
            setStatus("This GIF has not loaded. Press ⌘Return to copy its link.")
            return
        }
        copy(confirmation: "Copied GIF") {
            $0.setData(data, forType: NSPasteboard.PasteboardType("com.compuserve.gif"))
        }
    }

    private func copy(confirmation: String, write: (NSPasteboard) -> Bool) {
        guard !isClosing else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard write(pasteboard) else {
            setStatus("Could not copy to the clipboard.")
            return
        }
        isClosing = true
        searchTask?.cancel()
        setStatus("✓ \(confirmation)", color: \.good)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { NSApp.terminate(nil) }
    }

    private func render() {
        var text = ""
        var isSearching = false
        switch state {
        case .idle:
            setStatus("GIF Search")
        case .searching:
            isSearching = true
            setStatus("Searching…")
        case .results:
            setStatus("\(selection + 1) of \(tiles.count) · \(tiles[selection].gif.title)")
        case .empty(let query):
            text = "No GIFs found for “\(query)”\nTry different words."
            setStatus("No results")
        case .failed(let reason):
            text = "Could not search Tenor\n\(reason)\nPress Return to try again."
            setStatus("Search failed", color: \.bad)
        }
        if case .idle = state { intro.isHidden = false } else { intro.isHidden = true }
        message.stringValue = text
        message.isHidden = text.isEmpty
        grid.alphaValue = isSearching ? 0.4 : 1
        if isSearching { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
    }

    private func setStatus(_ text: String, color: KeyPath<PickerTheme, RGBA> = \.quiet) {
        status.stringValue = text
        statusColor = color
        status.textColor = theme[keyPath: color].color
    }

    private func buildWindow() {
        window.level = .floating
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isMovableByWindowBackground = true
        window.title = "GIF Search"
        window.onCommandReturn = { [weak self] in
            guard let self, let tile = self.currentTile() else { return }
            self.copyLink(of: tile.gif)
        }

        let root = NSView(frame: NSRect(origin: .zero, size: Self.size))
        root.wantsLayer = true
        root.layer?.cornerRadius = 22
        root.layer?.cornerCurve = .continuous
        root.layer?.masksToBounds = true
        root.layer?.borderWidth = 0.75
        window.contentView = root

        frost.material = .hudWindow
        frost.blendingMode = .behindWindow
        frost.state = .active
        for view in [frost, tint, fill] {
            view.frame = root.bounds
            view.autoresizingMask = [.width, .height]
            view.wantsLayer = true
            root.addSubview(view)
        }

        icon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: 18, weight: .medium)

        field.font = .systemFont(ofSize: 18.5)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        field.setAccessibilityLabel("Search GIFs")

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = grid

        let badge = NSImageView()
        badge.image = NSImage(systemSymbolName: "photo.fill", accessibilityDescription: nil)
        badge.contentTintColor = .secondaryLabelColor
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 9
        badge.layer?.backgroundColor = NSColor.gray.withAlphaComponent(0.08).cgColor
        let title = NSTextField(labelWithString: "Search for a GIF")
        title.font = .systemFont(ofSize: 14, weight: .medium)
        let detail = NSTextField(labelWithString: "Type a word or phrase to search Tenor.")
        detail.font = .systemFont(ofSize: 12.5)
        detail.textColor = .secondaryLabelColor
        intro.orientation = .vertical
        intro.alignment = .centerX
        intro.spacing = 8
        for view in [badge, title, detail] { intro.addArrangedSubview(view) }
        intro.setCustomSpacing(14, after: badge)
        let introConstraints = [
            badge.widthAnchor.constraint(equalToConstant: 42),
            badge.heightAnchor.constraint(equalToConstant: 42),
            intro.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            intro.centerYAnchor.constraint(equalTo: root.centerYAnchor),
        ]

        message.alignment = .center
        message.font = .systemFont(ofSize: 14)
        message.isSelectable = false

        status.font = .systemFont(ofSize: 11)
        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        hints.font = .systemFont(ofSize: 11, weight: .medium)

        for line in [topLine, bottomLine] {
            line.wantsLayer = true
            line.heightAnchor.constraint(equalToConstant: 0.75).isActive = true
        }
        for view in [icon, field, spinner, topLine, scroll, intro, message, bottomLine, status, hints] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate(introConstraints)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 18),
            icon.centerYAnchor.constraint(equalTo: root.topAnchor, constant: 28),
            icon.widthAnchor.constraint(equalToConstant: 24),
            field.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            field.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            field.trailingAnchor.constraint(equalTo: spinner.leadingAnchor, constant: -10),
            spinner.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -18),
            spinner.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            spinner.widthAnchor.constraint(equalToConstant: 16),

            topLine.topAnchor.constraint(equalTo: root.topAnchor, constant: 56),
            topLine.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            topLine.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topLine.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomLine.topAnchor),
            message.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            message.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            message.widthAnchor.constraint(lessThanOrEqualToConstant: 480),

            bottomLine.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bottomLine.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bottomLine.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -44),
            status.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            status.centerYAnchor.constraint(equalTo: root.bottomAnchor, constant: -22),
            status.trailingAnchor.constraint(lessThanOrEqualTo: hints.leadingAnchor, constant: -16),
            hints.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            hints.centerYAnchor.constraint(equalTo: status.centerYAnchor),
        ])
    }

    private func center() {
        let screens = NSScreen.screens
        if let primary = screens.first,
           let launcher = NSRunningApplication.runningApplications(withBundleIdentifier: "anomaly.switchblade").first,
           let windows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] {
            let scales: [CGFloat] = [0.9, 1, 1.15, 1.3]
            for info in windows {
                guard info[kCGWindowOwnerPID as String] as? pid_t == launcher.processIdentifier,
                      info[kCGWindowLayer as String] as? Int == NSWindow.Level.statusBar.rawValue,
                      let bounds = info[kCGWindowBounds as String] as? [String: Any],
                      let panel = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                      let scale = scales.first(where: { (Self.size.width * $0).rounded() == panel.width }),
                      panel.height > 0, panel.height <= (Self.size.height * scale).rounded()
                else { continue }
                let top = primary.frame.maxY - panel.minY
                let midpoint = NSPoint(x: panel.midX, y: top - panel.height / 2)
                guard screens.contains(where: { $0.frame.contains(midpoint) }) else { continue }
                window.setFrameTopLeftPoint(NSPoint(x: (panel.midX - Self.size.width / 2).rounded(), y: top))
                return
            }
        }

        let mouse = NSEvent.mouseLocation
        let screen = screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return window.center() }
        let freeWidth = max(0, area.width - Self.size.width)
        let freeHeight = max(0, area.height - Self.size.height)
        window.setFrameTopLeftPoint(NSPoint(
            x: area.minX + (freeWidth / 2).rounded(),
            y: area.maxY - min(freeHeight * 0.40, area.height * 0.22).rounded()))
    }

    // The menu is not visible, but the field needs it for the editing shortcuts.
    private func buildMenu() {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let app = NSMenu(title: "GIF Search")
        app.addItem(withTitle: "Close", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "w")
        app.addItem(withTitle: "Quit GIF Search", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let main = NSMenu()
        for submenu in [app, edit] {
            let item = NSMenuItem()
            item.submenu = submenu
            main.addItem(item)
        }
        NSApp.mainMenu = main
    }
}

func check(_ query: String) async -> Int32 {
    do {
        let gifs = try await Tenor.search(query)
        guard !gifs.isEmpty else {
            print("FAIL: no GIFs found for \"\(query)\"")
            return 1
        }
        // Tenor also returns GIFs with one frame, so look for the first animated one.
        for gif in gifs {
            let data = try await Tenor.data(for: gif)
            let frames = Tenor.frameCount(data)
            guard frames > 1 else { continue }
            print("OK: \(gifs.count) GIFs for \"\(query)\"")
            print("Animated: \(gif.title)")
            print("URL: \(gif.url.absoluteString)")
            print("Data: \(data.count) bytes, \(frames) frames")
            return 0
        }
        print("FAIL: no animated GIFs found for \"\(query)\"")
        return 1
    } catch {
        print("FAIL: \(error.localizedDescription)")
        return 1
    }
}

if let flag = CommandLine.arguments.firstIndex(of: "--check") {
    let query = CommandLine.arguments.dropFirst(flag + 1).joined(separator: " ")
    guard !query.isEmpty else {
        print("Usage: Picker --check <query>")
        exit(2)
    }
    Task { exit(await check(query)) }
    dispatchMain()
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let picker = Picker()
    app.delegate = picker
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(picker) { app.run() }
}
