import AppKit
import CoreImage
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Capture

/// Takes screenshots (area, window, whole screen) after an optional delay.
/// Every capture goes straight to the clipboard; the editor opens afterwards if wanted.
@MainActor
final class ScreenshotCapture: ObservableObject {
    static let shared = ScreenshotCapture()

    enum Mode: String, CaseIterable, Identifiable {
        case area, window, screen
        var id: String { rawValue }
        var title: String {
            switch self {
            case .area: "Bereich"
            case .window: "Fenster"
            case .screen: "Bildschirm"
            }
        }
        var symbol: String {
            switch self {
            case .area: "rectangle.dashed"
            case .window: "macwindow"
            case .screen: "display"
            }
        }
        var tint: Color {
            switch self {
            case .area: .blue
            case .window: .green
            case .screen: .purple
            }
        }
        fileprivate var arguments: [String] {
            switch self {
            case .area: ["-i"]
            case .window: ["-iW"]
            case .screen: []
            }
        }
    }

    /// Seconds to wait before the capture starts (0–10).
    @AppStorage("screenshot.delay") var delay = 0
    /// Open the editor after each capture.
    @AppStorage("screenshot.openEditor") var openEditor = true
    /// Seconds left before a delayed capture starts; nil when no countdown runs.
    @Published private(set) var countdown: Int?
    /// Captures of this app, newest first.
    @Published private(set) var recent: [URL] = []
    /// Set when macOS refused the capture because the screen-recording permission is missing.
    @Published private(set) var needsPermission = false

    static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("Crohniq Dock/Screenshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()
    private static let keep = 30
    private var countdownTask: Task<Void, Never>?

    private init() { refresh() }

    func start(_ mode: Mode) {
        guard countdown == nil else { cancel(); return }
        // Without the screen-recording permission macOS silently produces no image.
        guard CGPreflightScreenCaptureAccess() else {
            needsPermission = true
            HintBubble.shared.screenRecordingMissing()
            return
        }
        needsPermission = false
        let seconds = max(0, min(delay, 10))
        countdownTask = Task { [weak self] in
            guard let self else { return }
            var left = seconds
            while left > 0 {
                self.countdown = left
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { self.countdown = nil; return }
                left -= 1
            }
            self.countdown = nil
            // Let the hover panel close before the screen is captured.
            try? await Task.sleep(for: .milliseconds(250))
            self.run(mode)
        }
    }

    func cancel() {
        countdownTask?.cancel()
        countdownTask = nil
        countdown = nil
    }

    private func run(_ mode: Mode) {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd 'um' HH.mm.ss"
        let url = Self.folder.appendingPathComponent("Bildschirmfoto \(fmt.string(from: Date())).png")
        Shell.runAsync("/usr/sbin/screencapture", mode.arguments + [url.path]) { _ in
            Task { @MainActor in
                // Cancelled area or window selections leave no file.
                guard FileManager.default.fileExists(atPath: url.path), let image = NSImage(contentsOf: url) else { return }
                Self.copyToClipboard(image)
                self.refresh()
                if self.openEditor { ScreenshotEditorWindow.open(url) }
            }
        }
    }

    static func copyToClipboard(_ image: NSImage) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([image])
    }

    func refresh() {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: Self.folder, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
        let sorted = files.filter { $0.pathExtension.lowercased() == "png" }.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a > b
        }
        for old in sorted.dropFirst(Self.keep) { try? FileManager.default.removeItem(at: old) }
        recent = Array(sorted.prefix(Self.keep))
    }
}

/// Hover list of the screenshot widget: modes, delay slider, editor switch and recent captures.
struct ScreenshotHoverList: View {
    @ObservedObject private var capture = ScreenshotCapture.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "camera.viewfinder").font(.title3)
                Text("Bildschirmfoto").font(.headline)
                Spacer()
                if let left = capture.countdown {
                    Button("Abbrechen (\(left) s)") { capture.cancel() }.controlSize(.small)
                }
            }
            if capture.needsPermission || !CGPreflightScreenCaptureAccess() {
                Button { HintBubble.shared.screenRecordingMissing() } label: {
                    Label("Freigabe „Bildschirmaufnahme“ fehlt", systemImage: "exclamationmark.circle.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain).foregroundStyle(.orange)
            }
            HStack(spacing: 8) {
                ForEach(ScreenshotCapture.Mode.allCases) { mode in
                    Button {
                        HoverPanel.shared.close()
                        capture.start(mode)
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: mode.symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(mode.tint)
                            Text(mode.title).font(.caption)
                        }
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(RoundedRectangle(cornerRadius: 8).fill(mode.tint.opacity(0.15)))
                    }
                    .buttonStyle(.plain)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(capture.delay == 0 ? "Sofort auslösen" : "Auslösen nach \(capture.delay) Sekunden")
                    .font(.caption).foregroundStyle(Theme.secondary)
                Slider(value: Binding(get: { Double(capture.delay) }, set: { capture.delay = Int($0.rounded()) }),
                       in: 0...10, step: 1)
            }
            Toggle("Danach im Editor öffnen", isOn: $capture.openEditor).toggleStyle(.switch).controlSize(.small)
            Text("Jedes Bildschirmfoto liegt sofort in der Zwischenablage.")
                .font(.caption).foregroundStyle(Theme.secondary)
            if !capture.recent.isEmpty {
                Text("ZULETZT · KLICK ÖFFNET DEN EDITOR").font(.caption.weight(.bold)).foregroundStyle(Theme.secondary)
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 6)], spacing: 6) {
                        ForEach(capture.recent.prefix(12), id: \.self) { url in
                            ScreenshotThumb(url: url)
                        }
                    }
                }
                .hoverListScroll(maxHeight: 260)
            }
        }
        .padding(.horizontal, 12)
    }
}

private struct ScreenshotThumb: View {
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Color.gray.opacity(0.2)
            }
        }
        .frame(height: 62)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.white.opacity(0.25), lineWidth: 0.75))
        .contentShape(Rectangle())
        .onTapGesture {
            HoverPanel.shared.close()
            ScreenshotEditorWindow.open(url)
        }
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .help(url.deletingPathExtension().lastPathComponent)
        .task(id: url) {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceThumbnailMaxPixelSize: 300,
                  ] as CFDictionary) else { return }
            image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }
    }
}

// MARK: - Editor window

@MainActor
enum ScreenshotEditorWindow {
    private static var windows: [NSWindow] = []

    static func open(_ url: URL) {
        guard let image = NSImage(contentsOf: url),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let model = ScreenshotEditorModel(image: cg, sourceURL: url)
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: max(860, min(screen.width * 0.8, 1300)), height: max(560, min(screen.height * 0.85, 900))),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable],
                         backing: .buffered, defer: false)
        w.title = "Bildschirmfoto bearbeiten"
        w.isReleasedWhenClosed = false
        let size = w.contentRect(forFrameRect: w.frame).size
        let host = NSHostingView(rootView: ScreenshotEditorView(model: model) { [weak w] in w?.close() })
        // Keep the window at the chosen size instead of shrinking it to the view's ideal size.
        host.sizingOptions = [.minSize]
        w.contentView = host
        w.setContentSize(size)
        w.center()
        windows.append(w)
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { note in
            MainActor.assumeIsolated { windows.removeAll { $0 === note.object as? NSWindow } }
        }
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }
}

// MARK: - Editor model

enum EditorTool: String, CaseIterable, Identifiable {
    case line, arrow, rect, ellipse, highlight, pixelate, text, counter, crop
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .line: "line.diagonal"
        case .arrow: "arrow.up.right"
        case .rect: "rectangle"
        case .ellipse: "circle"
        case .highlight: "highlighter"
        case .pixelate: "checkerboard.rectangle"
        case .text: "textformat"
        case .counter: "number"
        case .crop: "crop"
        }
    }
    var title: String {
        switch self {
        case .line: "Linie"
        case .arrow: "Pfeil"
        case .rect: "Rechteck"
        case .ellipse: "Ellipse"
        case .highlight: "Markieren"
        case .pixelate: "Verpixeln"
        case .text: "Text"
        case .counter: "Nummer"
        case .crop: "Zuschneiden"
        }
    }
}

struct EditorMark: Identifiable {
    enum Kind { case line, arrow, rect, ellipse, highlight, pixelate, text(String), counter(Int) }
    let id = UUID()
    var kind: Kind
    /// Start and end point in image pixels, origin top-left.
    var from: CGPoint
    var to: CGPoint
    var color: NSColor
    var width: CGFloat

    var rect: CGRect {
        CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(to.x - from.x), height: abs(to.y - from.y))
    }
}

@MainActor
final class ScreenshotEditorModel: ObservableObject {
    static let palette: [NSColor] = [
        NSColor(red: 0.30, green: 0.85, blue: 0.40, alpha: 1), .systemRed, .systemYellow, .systemBlue,
        .systemPurple, .systemTeal, .black, .white,
    ]

    private(set) var image: CGImage
    private(set) var pixelated: CGImage
    let sourceURL: URL
    @Published var marks: [EditorMark] = []
    @Published var crop: CGRect?
    @Published var tool: EditorTool = .arrow
    @Published var color: NSColor = .systemRed
    @Published var lineWidth: CGFloat = 4
    @Published var zoom: CGFloat? = nil // nil = fit
    @Published var draft: EditorMark?
    @Published var cropDraft: CGRect?
    @Published var status: String?
    private var undoStack: [([EditorMark], CGRect?)] = []

    var pixelSize: CGSize { CGSize(width: image.width, height: image.height) }
    var backing: CGFloat { NSScreen.main?.backingScaleFactor ?? 2 }

    init(image: CGImage, sourceURL: URL) {
        self.image = image
        self.sourceURL = sourceURL
        pixelated = Self.makePixelated(image)
    }

    private static func makePixelated(_ image: CGImage) -> CGImage {
        let ci = CIImage(cgImage: image)
        let block = max(8, CGFloat(min(image.width, image.height)) / 90)
        let pix = ci.clampedToExtent().applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: block]).cropped(to: ci.extent)
        return CIContext().createCGImage(pix, from: ci.extent) ?? image
    }

    private var imageHistory: [(CGImage, [EditorMark])] = []

    /// Cuts the picture to the crop frame right away; the marks so far are burnt in.
    func applyCrop() {
        guard crop != nil, let out = render() else { return }
        imageHistory.append((image, marks))
        undoStack.removeAll()
        image = out
        pixelated = Self.makePixelated(out)
        marks = []
        crop = nil
        objectWillChange.send()
    }

    private func snapshot() { undoStack.append((marks, crop)) }

    func add(_ mark: EditorMark) { snapshot(); marks.append(mark) }

    func setCrop(_ rect: CGRect) {
        guard rect.width > 4, rect.height > 4 else { return }
        snapshot()
        crop = rect.intersection(CGRect(origin: .zero, size: pixelSize))
    }

    func undo() {
        guard let last = undoStack.popLast() else {
            // Step back over an applied crop.
            if let previous = imageHistory.popLast() {
                image = previous.0
                pixelated = Self.makePixelated(previous.0)
                marks = previous.1
                crop = nil
                objectWillChange.send()
            }
            return
        }
        marks = last.0
        crop = last.1
    }

    var canUndo: Bool { !undoStack.isEmpty || !imageHistory.isEmpty }

    var nextCounter: Int {
        var highest = 0
        for mark in marks {
            if case .counter(let n) = mark.kind { highest = max(highest, n) }
        }
        return highest + 1
    }

    // MARK: Rendering

    /// The edited picture in full resolution, cropped if a crop is set.
    func render() -> CGImage? {
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Flip so that drawing uses top-left image coordinates, like the marks.
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        let full = CGRect(x: 0, y: 0, width: w, height: h)
        drawImage(image, in: full, ctx: ctx)
        for mark in marks { draw(mark, in: ctx) }
        guard let out = ctx.makeImage() else { return nil }
        if let crop {
            return out.cropping(to: crop.integral)
        }
        return out
    }

    private func drawImage(_ img: CGImage, in rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(img, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    private func draw(_ m: EditorMark, in ctx: CGContext) {
        let color = m.color.cgColor
        ctx.saveGState()
        ctx.setStrokeColor(color)
        ctx.setFillColor(color)
        ctx.setLineWidth(m.width)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        switch m.kind {
        case .line:
            ctx.move(to: m.from); ctx.addLine(to: m.to); ctx.strokePath()
        case .arrow:
            ctx.move(to: m.from); ctx.addLine(to: m.to); ctx.strokePath()
            let head = Self.arrowHead(from: m.from, to: m.to, width: m.width)
            ctx.move(to: head[0]); ctx.addLine(to: m.to); ctx.addLine(to: head[1]); ctx.closePath(); ctx.fillPath()
        case .rect:
            ctx.stroke(m.rect)
        case .ellipse:
            ctx.strokeEllipse(in: m.rect)
        case .highlight:
            ctx.setBlendMode(.multiply)
            ctx.setFillColor(m.color.withAlphaComponent(0.45).cgColor)
            ctx.fill(m.rect)
        case .pixelate:
            ctx.clip(to: m.rect)
            drawImage(pixelated, in: CGRect(x: 0, y: 0, width: image.width, height: image.height), ctx: ctx)
        case .text(let string):
            let font = NSFont.systemFont(ofSize: max(14, m.width * 6), weight: .semibold)
            let attr = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: m.color])
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            attr.draw(at: m.from)
            NSGraphicsContext.restoreGraphicsState()
        case .counter(let n):
            let d = max(22, m.width * 7)
            let circle = CGRect(x: m.from.x - d / 2, y: m.from.y - d / 2, width: d, height: d)
            ctx.fillEllipse(in: circle)
            let font = NSFont.systemFont(ofSize: d * 0.55, weight: .bold)
            let textColor: NSColor = m.color.isLight ? .black : .white
            let attr = NSAttributedString(string: "\(n)", attributes: [.font: font, .foregroundColor: textColor])
            let size = attr.size()
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            attr.draw(at: CGPoint(x: m.from.x - size.width / 2, y: m.from.y - size.height / 2))
            NSGraphicsContext.restoreGraphicsState()
        }
        ctx.restoreGState()
    }

    static func arrowHead(from: CGPoint, to: CGPoint, width: CGFloat) -> [CGPoint] {
        let angle = atan2(to.y - from.y, to.x - from.x)
        let len = max(14, width * 4.5)
        let spread: CGFloat = .pi / 7
        return [
            CGPoint(x: to.x - len * cos(angle - spread), y: to.y - len * sin(angle - spread)),
            CGPoint(x: to.x - len * cos(angle + spread), y: to.y - len * sin(angle + spread)),
        ]
    }

    // MARK: Output

    func copyToClipboard() {
        guard let out = render() else { return }
        ScreenshotCapture.copyToClipboard(NSImage(cgImage: out, size: NSSize(width: CGFloat(out.width) / backing,
                                                                               height: CGFloat(out.height) / backing)))
        flash("In der Zwischenablage")
    }

    func save() {
        guard let out = render() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.nameFieldStringValue = sourceURL.deletingPathExtension().lastPathComponent + ".png"
        panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let rep = NSBitmapImageRep(cgImage: out)
        let isJPEG = ["jpg", "jpeg"].contains(url.pathExtension.lowercased())
        guard let data = rep.representation(using: isJPEG ? .jpeg : .png, properties: isJPEG ? [.compressionFactor: 0.9] : [:]) else { return }
        do {
            try data.write(to: url)
            flash("Gespeichert: \(url.lastPathComponent)")
        } catch {
            flash("Speichern fehlgeschlagen")
        }
    }

    private func flash(_ text: String) {
        status = text
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            if self?.status == text { self?.status = nil }
        }
    }
}

private extension NSColor {
    var isLight: Bool {
        guard let c = usingColorSpace(.sRGB) else { return false }
        return 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent > 0.6
    }
}

// MARK: - Editor view

struct ScreenshotEditorView: View {
    @ObservedObject var model: ScreenshotEditorModel
    let close: () -> Void
    @State private var textPoint: CGPoint?
    @State private var textValue = ""
    @FocusState private var textFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            GeometryReader { geo in
                let scale = viewScale(for: geo.size)
                ScrollView([.horizontal, .vertical]) {
                    canvas(scale: scale)
                        .frame(width: model.pixelSize.width * scale, height: model.pixelSize.height * scale)
                        .padding(20)
                        .frame(minWidth: geo.size.width, minHeight: geo.size.height)
                }
                .background(Color(nsColor: .underPageBackgroundColor))
            }
            if let status = model.status {
                Text(status).font(.callout).padding(6).frame(maxWidth: .infinity).background(.bar)
            }
        }
        .frame(minWidth: 820, minHeight: 520)
    }

    // MARK: Toolbar

    private var toolbar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Button { model.save() } label: { Label("Speichern", systemImage: "square.and.arrow.down") }
                    .help("Speichern … (⌘S)").keyboardShortcut("s")
                Button { model.copyToClipboard() } label: { Label("In Zwischenablage", systemImage: "doc.on.clipboard") }
                    .help("Bearbeitete Version in die Zwischenablage (⇧⌘C)").keyboardShortcut("c", modifiers: [.command, .shift])
                Button { model.undo() } label: { Label("Rückgängig", systemImage: "arrow.uturn.backward") }
                    .help("Rückgängig (⌘Z)").keyboardShortcut("z").disabled(!model.canUndo)
                if model.crop != nil {
                    Button { model.applyCrop() } label: { Label("Zuschneiden", systemImage: "crop") }
                        .buttonStyle(.borderedProminent)
                        .help("Bild auf den Rahmen zuschneiden (↩)").keyboardShortcut(.return, modifiers: [])
                }
                Spacer()
                Button { model.zoom = max(0.1, (model.zoom ?? 0.5) / 1.25) } label: { Image(systemName: "minus.magnifyingglass") }
                    .help("Verkleinern").keyboardShortcut("-")
                Button { model.zoom = min(8, (model.zoom ?? 0.5) * 1.25) } label: { Image(systemName: "plus.magnifyingglass") }
                    .help("Vergrössern").keyboardShortcut("+")
                Button { model.zoom = nil } label: { Image(systemName: "arrow.up.left.and.down.right.magnifyingglass") }
                    .help("Ins Fenster einpassen").keyboardShortcut("0")
                Button { model.zoom = 1 / model.backing } label: { Text("1:1").font(.caption.weight(.semibold)) }
                    .help("Originalgrösse")
                Button("Fertig") { model.copyToClipboard(); close() }
                    .help("Bearbeitete Version in die Zwischenablage und schliessen (⌘↩)")
                    .keyboardShortcut(.return, modifiers: .command)
            }
            HStack(spacing: 8) {
                ForEach(EditorTool.allCases) { tool in
                    Button { model.tool = tool } label: {
                        Image(systemName: tool.symbol)
                            .frame(width: 26, height: 22)
                            .background(RoundedRectangle(cornerRadius: 5).fill(model.tool == tool ? Color.accentColor.opacity(0.35) : .clear))
                    }
                    .buttonStyle(.plain)
                    .help(tool.title)
                }
                Divider().frame(height: 20)
                ForEach(Array(ScreenshotEditorModel.palette.enumerated()), id: \.offset) { _, c in
                    Button { model.color = c } label: {
                        Circle().fill(Color(nsColor: c)).frame(width: 14, height: 14)
                            .overlay(Circle().strokeBorder(model.color == c ? Color.accentColor : .gray.opacity(0.5), lineWidth: model.color == c ? 2.5 : 0.75))
                            .padding(2)
                    }
                    .buttonStyle(.plain)
                }
                Picker("", selection: $model.lineWidth) {
                    Text("Dünn").tag(CGFloat(2))
                    Text("Mittel").tag(CGFloat(4))
                    Text("Dick").tag(CGFloat(8))
                }
                .labelsHidden().frame(width: 80).help("Strichstärke")
                Spacer()
                Text(model.tool == .crop ? "Rahmen aufziehen, dann „Zuschneiden“" : model.tool.title)
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    /// Points per image pixel.
    private func viewScale(for size: CGSize) -> CGFloat {
        if let zoom = model.zoom { return zoom }
        let fit = min((size.width - 40) / model.pixelSize.width, (size.height - 40) / model.pixelSize.height)
        return max(0.05, min(fit, 1 / model.backing))
    }

    // MARK: Canvas

    private func canvas(scale k: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
          ZStack(alignment: .topLeading) {
            Image(decorative: model.image, scale: 1).resizable().interpolation(.high)
            Canvas { ctx, _ in
                for mark in model.marks + (model.draft.map { [$0] } ?? []) {
                    draw(mark, k: k, ctx: &ctx)
                }
                let shade = Path(CGRect(origin: .zero, size: CGSize(width: model.pixelSize.width * k, height: model.pixelSize.height * k)))
                if let crop = model.cropDraft ?? model.crop {
                    var outside = shade
                    outside.addRect(scaled(crop, k))
                    ctx.fill(outside, with: .color(.black.opacity(0.5)), style: FillStyle(eoFill: true))
                    ctx.stroke(Path(scaled(crop, k)), with: .color(.white), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                }
            }
          }
          .contentShape(Rectangle())
          .gesture(drawGesture(k: k))
            if let p = textPoint {
                TextField("Text", text: $textValue)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
                    .focused($textFocused)
                    .offset(x: p.x * k, y: p.y * k)
                    .onSubmit { commitText() }
                    .onExitCommand { textPoint = nil; textValue = "" }
            }
        }
    }

    private func scaled(_ r: CGRect, _ k: CGFloat) -> CGRect {
        CGRect(x: r.minX * k, y: r.minY * k, width: r.width * k, height: r.height * k)
    }

    private func draw(_ m: EditorMark, k: CGFloat, ctx: inout GraphicsContext) {
        let color = Color(nsColor: m.color)
        let from = CGPoint(x: m.from.x * k, y: m.from.y * k)
        let to = CGPoint(x: m.to.x * k, y: m.to.y * k)
        let lw = max(1, m.width * k)
        let style = StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round)
        switch m.kind {
        case .line:
            var p = Path(); p.move(to: from); p.addLine(to: to)
            ctx.stroke(p, with: .color(color), style: style)
        case .arrow:
            var p = Path(); p.move(to: from); p.addLine(to: to)
            ctx.stroke(p, with: .color(color), style: style)
            let head = ScreenshotEditorModel.arrowHead(from: m.from, to: m.to, width: m.width)
            var h = Path()
            h.move(to: CGPoint(x: head[0].x * k, y: head[0].y * k)); h.addLine(to: to)
            h.addLine(to: CGPoint(x: head[1].x * k, y: head[1].y * k)); h.closeSubpath()
            ctx.fill(h, with: .color(color))
        case .rect:
            ctx.stroke(Path(scaled(m.rect, k)), with: .color(color), style: style)
        case .ellipse:
            ctx.stroke(Path(ellipseIn: scaled(m.rect, k)), with: .color(color), style: style)
        case .highlight:
            ctx.fill(Path(scaled(m.rect, k)), with: .color(color.opacity(0.45)))
        case .pixelate:
            var inner = ctx
            inner.clip(to: Path(scaled(m.rect, k)))
            inner.draw(Image(decorative: model.pixelated, scale: 1).resizable(),
                       in: CGRect(x: 0, y: 0, width: model.pixelSize.width * k, height: model.pixelSize.height * k))
        case .text(let s):
            let size = max(14, m.width * 6) * k
            ctx.draw(Text(s).font(.system(size: size, weight: .semibold)).foregroundColor(color), at: from, anchor: .topLeading)
        case .counter(let n):
            let d = max(22, m.width * 7) * k
            ctx.fill(Path(ellipseIn: CGRect(x: from.x - d / 2, y: from.y - d / 2, width: d, height: d)), with: .color(color))
            ctx.draw(Text("\(n)").font(.system(size: d * 0.55, weight: .bold))
                        .foregroundColor(m.color.isLight ? .black : .white), at: from)
        }
    }

    private func drawGesture(k: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard textPoint == nil else { return }
                let start = CGPoint(x: value.startLocation.x / k, y: value.startLocation.y / k)
                let now = CGPoint(x: value.location.x / k, y: value.location.y / k)
                switch model.tool {
                case .crop:
                    model.cropDraft = CGRect(x: min(start.x, now.x), y: min(start.y, now.y),
                                             width: abs(now.x - start.x), height: abs(now.y - start.y))
                case .text, .counter:
                    break
                default:
                    model.draft = EditorMark(kind: markKind(), from: start, to: now, color: model.color, width: model.lineWidth * model.backing)
                }
            }
            .onEnded { value in
                let start = CGPoint(x: value.startLocation.x / k, y: value.startLocation.y / k)
                switch model.tool {
                case .crop:
                    if let r = model.cropDraft { model.setCrop(r) }
                    model.cropDraft = nil
                case .text:
                    if textPoint != nil { commitText() }
                    textPoint = start
                    textValue = ""
                    DispatchQueue.main.async { textFocused = true }
                case .counter:
                    model.add(EditorMark(kind: .counter(model.nextCounter), from: start, to: start,
                                         color: model.color, width: model.lineWidth * model.backing))
                default:
                    if let d = model.draft, hypot(d.to.x - d.from.x, d.to.y - d.from.y) > 3 { model.add(d) }
                    model.draft = nil
                }
            }
    }

    private func markKind() -> EditorMark.Kind {
        switch model.tool {
        case .line: .line
        case .arrow: .arrow
        case .rect: .rect
        case .ellipse: .ellipse
        case .highlight: .highlight
        case .pixelate: .pixelate
        default: .rect
        }
    }

    private func commitText() {
        defer { textPoint = nil; textValue = "" }
        let text = textValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let p = textPoint, !text.isEmpty else { return }
        model.add(EditorMark(kind: .text(text), from: p, to: p, color: model.color, width: model.lineWidth * model.backing))
    }
}
