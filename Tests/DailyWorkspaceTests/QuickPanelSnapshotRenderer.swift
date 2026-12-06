import AppKit
import SwiftUI

@testable import DailyWorkspace

/// Draws the panel as the owner sees it: the skin on the dark HUD material, rounded and shadowed, over a deep
/// blue-purple desktop gradient with a margin. The window is ordered in 30,000 pt off every display and never becomes
/// key; the image is the window server's composite (`WindowServerCapture`), falling back to `cacheDisplay`.
@MainActor
struct PanelRenderer {
    static let margin: CGFloat = 56
    let directory: URL
    /// Pixels per point. Nil keeps the window's backing scale (2 on a Retina Mac).
    var scale: CGFloat?

    func render(_ controller: QuickPanelController, name: String) throws {
        let factor = CGFloat(controller.interfaceSize.scale)
        let panel = CGSize(
            width: (PascalMetrics.panelSize.width * factor).rounded(),
            height: (PascalMetrics.panelSize.height * factor).rounded())
        let size = CGSize(width: panel.width + 2 * Self.margin, height: panel.height + 2 * Self.margin)
        let window = PanelWindow(
            contentRect: NSRect(origin: CGPoint(x: -30_000, y: -30_000), size: size), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.appearance = NSAppearance(named: .darkAqua)
        let backdrop = PanelBackdrop(frame: NSRect(origin: .zero, size: size))
        let origin = CGPoint(x: Self.margin, y: Self.margin)
        backdrop.addSubview(surface(controller, frame: NSRect(origin: origin, size: panel)))
        window.contentView = backdrop
        defer {
            window.orderOut(nil)
            window.contentView = nil
            window.close()
        }
        window.orderFrontRegardless()
        // The skin fades and scales in on appear (0.14 s); wait well past it, and for async loads.
        RunLoopSpin.spin(for: 0.6)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        RunLoopSpin.spin(for: 0.15)
        var png: Data?
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance { png = capture(window, size: size) }
        guard let png else { throw TestFailure("\(name): the panel could not be drawn") }
        try png.write(to: directory.appendingPathComponent("\(name).png"))
    }

    /// The live panel's layers (`QuickPanelController.installBackground`): HUD glass, rounded, the skin on top.
    private func surface(_ controller: QuickPanelController, frame: NSRect) -> NSView {
        let radius = PascalMetrics.panelCornerRadius
        let bounds = NSRect(origin: .zero, size: frame.size)
        let shadow = NSView(frame: frame)
        shadow.wantsLayer = true
        shadow.layer?.shadowColor = NSColor.black.cgColor
        shadow.layer?.shadowOpacity = 0.55
        shadow.layer?.shadowRadius = 28
        shadow.layer?.shadowOffset = CGSize(width: 0, height: -12)
        shadow.layer?.shadowPath = CGPath(
            roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        let glass = NSVisualEffectView(frame: bounds)
        glass.material = .hudWindow
        glass.blendingMode = .withinWindow
        glass.state = .active
        glass.appearance = NSAppearance(named: .darkAqua)
        glass.wantsLayer = true
        glass.layer?.cornerRadius = radius
        glass.layer?.cornerCurve = .continuous
        glass.layer?.masksToBounds = true
        let hosting = NSHostingView(rootView: QuickPanelPascalSkin(controller: controller))
        hosting.frame = bounds
        hosting.sizingOptions = []
        glass.addSubview(hosting)
        shadow.addSubview(glass)
        return shadow
    }

    private func capture(_ window: NSWindow, size: CGSize) -> Data? {
        let image: NSBitmapImageRep
        if let composite = WindowServerCapture.image(of: window) {
            image = NSBitmapImageRep(cgImage: composite)
        } else if let view = window.contentView, let cached = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: cached)
            image = cached
        } else {
            return nil
        }
        image.size = size
        let pixels = scale ?? window.backingScaleFactor
        let wide = Int((size.width * pixels).rounded())
        guard image.pixelsWide != wide else { return image.representation(using: .png, properties: [:]) }
        guard
            let canvas = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: wide, pixelsHigh: Int((size.height * pixels).rounded()),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: canvas)
        else { return nil }
        canvas.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        image.draw(
            in: NSRect(origin: .zero, size: size), from: .zero, operation: .copy, fraction: 1, respectFlipped: false,
            hints: nil)
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        return canvas.representation(using: .png, properties: [:])
    }
}

/// A dark desktop: deep navy to violet, with a soft blue glow top right and a magenta one bottom left.
private final class PanelBackdrop: NSView {
    override func draw(_ dirtyRect: NSRect) {
        func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
            NSColor(
                srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
        }
        NSGradient(colors: [color(0x0A0E28), color(0x241A56), color(0x4A1C68)])?.draw(in: bounds, angle: -32)
        for (hex, x, y) in [(0x4678FF, 0.82, 0.86), (0xD646BE, 0.12, 0.1)] {
            let center = CGPoint(x: bounds.width * x, y: bounds.height * y)
            NSGradient(starting: color(hex, 0.38), ending: color(hex, 0))?.draw(
                fromCenter: center, radius: 0, toCenter: center, radius: bounds.width * 0.5, options: [])
        }
    }
}

/// Reports itself key so the skin draws its active state, without AppKit ever making it key or moving it on screen.
private final class PanelWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
