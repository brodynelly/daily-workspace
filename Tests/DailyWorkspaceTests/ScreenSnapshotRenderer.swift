import AppKit
import SwiftUI
import XCTest

/// The two appearances every snapshot is drawn in.
enum SnapshotAppearance: String, CaseIterable {
    case light, dark

    var appearance: NSAppearance? { NSAppearance(named: self == .light ? .aqua : .darkAqua) }
}

/// Draws a SwiftUI view as a whole macOS window (frame, title bar, toolbar and sidebar included) into a PNG.
///
/// The window is a real `NSWindow` ordered in 30,000 pt off every display, so the owner never sees it, and it never
/// becomes key or activates the app. The image is the window server's composite of that one window
/// (`WindowServerCapture`): a process's own windows need no Screen Recording permission, and unlike `cacheDisplay`
/// the composite includes glass and vibrancy views such as the native sidebar and toolbar. With no desktop behind
/// them, materials show their plain fill. If the window server returns nothing, the frame view is drawn with
/// `cacheDisplay` instead, which leaves the native sidebar and other glass areas blank.
@MainActor
struct SnapshotRenderer {
    /// Window frame sizes, outer edge to outer edge: a roomy desktop window and the narrow layout.
    static let sizes = [CGSize(width: 1440, height: 900), CGSize(width: 860, height: 620)]
    /// The main window's minimum width (`DailyWorkspaceApp`), for scenes that check the narrowest toolbar.
    static let minimumSize = CGSize(width: 760, height: 620)
    /// The main window's smallest frame: `DailyWorkspaceApp`'s 760×540 content minimum plus the 52 pt unified
    /// toolbar above it.
    static let smallestSize = CGSize(width: 760, height: 592)

    let directory: URL
    /// Pixels per point. Nil keeps the window's backing scale (2 on a Retina Mac).
    var scale: CGFloat?
    /// Matches the scene's `.windowToolbarStyle`; change both together.
    var toolbarStyle: NSWindow.ToolbarStyle = .unified

    /// Hosts `view`, lets it settle (async loads, entrance fades), then writes `<name>.png`. A presented sheet is
    /// drawn over the window where AppKit placed it.
    @discardableResult
    func render(
        _ view: some View, name: String, appearance: SnapshotAppearance, size: CGSize,
        settle: TimeInterval = 0.8, until ready: () -> Bool = { true }
    ) throws -> URL {
        let window = makeWindow(AnyView(view), appearance: appearance, size: size)
        defer { tearDown(window) }
        // Ordered in without activating the app or taking key status from the owner's frontmost window.
        window.orderFrontRegardless()
        RunLoopSpin.spin(for: settle)
        RunLoopSpin.spin(until: ready, timeout: 5)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        RunLoopSpin.spin(for: 0.2)

        var image: NSBitmapImageRep?
        (window.appearance ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance {
            image = capture(window)
        }
        guard let image, let png = image.representation(using: .png, properties: [:]) else {
            throw TestFailure("\(name): the window could not be drawn")
        }
        let url = directory.appendingPathComponent("\(name).png")
        try png.write(to: url)
        return url
    }

    private func makeWindow(_ view: AnyView, appearance: SnapshotAppearance, size: CGSize) -> NSWindow {
        let controller = NSHostingController(rootView: view)
        // Bridge `.toolbar {}` items and `.navigationTitle` to the NSWindow, as a SwiftUI scene does.
        controller.sceneBridgingOptions = [.toolbars, .title]
        controller.sizingOptions = []
        let frame = NSRect(origin: CGPoint(x: -30_000, y: -30_000), size: size)
        let window = SnapshotWindow(
            contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance.appearance
        window.toolbarStyle = toolbarStyle
        window.title = "Daily Workspace"
        window.contentViewController = controller
        window.setFrame(frame, display: false)
        return window
    }

    private func tearDown(_ window: NSWindow) {
        if let sheet = window.attachedSheet { window.endSheet(sheet) }
        window.orderOut(nil)
        window.contentViewController = nil
        window.close()
        RunLoopSpin.spin(for: 0.05)
    }

    /// The window with any attached sheet drawn where AppKit placed it, at `scale` (or the backing scale).
    private func capture(_ window: NSWindow) -> NSBitmapImageRep? {
        guard let base = image(of: window) else { return nil }
        var layers = [SnapshotLayer(image: base, origin: .zero)]
        if let sheet = window.attachedSheet, let overlay = image(of: sheet) {
            let origin = CGPoint(x: sheet.frame.minX - window.frame.minX, y: sheet.frame.minY - window.frame.minY)
            layers.append(SnapshotLayer(image: overlay, origin: origin))
        }
        return flatten(layers, size: window.frame.size, scale: scale ?? window.backingScaleFactor)
    }

    private func image(of window: NSWindow) -> NSBitmapImageRep? {
        if let image = WindowServerCapture.image(of: window) {
            let rep = NSBitmapImageRep(cgImage: image)
            rep.size = window.frame.size
            return rep
        }
        guard let frameView = window.contentView?.superview else { return nil }
        frameView.layoutSubtreeIfNeeded()
        let bounds = frameView.bounds
        guard let rep = Self.bitmap(size: bounds.size, scale: window.backingScaleFactor) else { return nil }
        frameView.cacheDisplay(in: bounds, to: rep)
        return rep
    }

    private func flatten(_ layers: [SnapshotLayer], size: CGSize, scale: CGFloat) -> NSBitmapImageRep? {
        guard let canvas = Self.bitmap(size: size, scale: scale),
            let context = NSGraphicsContext(bitmapImageRep: canvas)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        for layer in layers {
            layer.image.draw(
                in: NSRect(origin: layer.origin, size: layer.image.size), from: .zero, operation: .sourceOver,
                fraction: 1, respectFlipped: false, hints: nil)
        }
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        return canvas
    }

    private static func bitmap(size: CGSize, scale: CGFloat) -> NSBitmapImageRep? {
        guard size.width > 0, size.height > 0,
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int((size.width * scale).rounded()),
                pixelsHigh: Int((size.height * scale).rounded()), bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        rep.size = size
        return rep
    }
}

/// One captured window and where its bottom-left corner sits in the main window, in points.
private struct SnapshotLayer {
    let image: NSBitmapImageRep
    let origin: CGPoint
}

/// The window server's composite of one of this process's own windows, from `CGWindowListCreateImage`. Apple
/// requires no Screen Recording consent for a process's own windows. The Swift SDK marks the function unavailable
/// in favour of ScreenCaptureKit (which always needs that consent), so it is looked up at run time; nil when the
/// symbol is gone or the window server returns no image.
enum WindowServerCapture {
    private typealias CreateImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

    private static let createImage: CreateImage? = {
        guard let symbol = dlsym(dlopen(nil, RTLD_NOW), "CGWindowListCreateImage") else { return nil }
        return unsafeBitCast(symbol, to: CreateImage.self)
    }()

    static func image(of window: NSWindow) -> CGImage? {
        guard window.windowNumber > 0, let createImage else { return nil }
        return createImage(
            .null, CGWindowListOption.optionIncludingWindow.rawValue, UInt32(window.windowNumber),
            CGWindowImageOption.boundsIgnoreFraming.rawValue
        )?.takeRetainedValue()
    }
}

/// Reports itself key and main so SwiftUI and AppKit draw controls and selection in their active state, without
/// AppKit ever making it key, and is never moved onto a screen.
private final class SnapshotWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Lets main-actor tasks, Combine sinks and SwiftUI updates run between synchronous test steps.
@MainActor
enum RunLoopSpin {
    static func spin(for seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            RunLoop.current.run(mode: .default, before: min(end, Date().addingTimeInterval(0.02)))
        }
    }

    /// Spins until `condition` holds or `timeout` passes; returns whether it held.
    @discardableResult
    static func spin(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < end else { return false }
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        return true
    }

    /// Runs `work` on the main actor and spins until it finishes (or `timeout` passes).
    @discardableResult
    static func wait(timeout: TimeInterval = 10, _ work: @escaping @MainActor () async -> Void) -> Bool {
        let flag = Flag()
        Task { @MainActor in
            await work()
            flag.done = true
        }
        return spin(until: { flag.done }, timeout: timeout)
    }

    private final class Flag {
        var done = false
    }
}
