import AppKit
import CoreText

/// Bundled fonts: the main window's Playground faces (Bricolage Grotesque, DM Sans, DM Mono; SIL OFL 1.1, see
/// `TextRole`), Outfit (SIL OFL 1.1) as a choosable Quick Panel font and optional VGA
/// (CC BY-SA 4.0).
/// The .app carries `Contents/Resources/Fonts` (Info.plist `ATSApplicationFontsPath`), and launch also
/// registers that folder for the process. Under `swift run` and in tests the folder is absent, silently.
enum BundledFonts {
    /// The Pascal panel's bundled IBM VGA face, registered at process scope once.
    static let vgaName: String? = {
        guard let url = Bundle.main.url(forResource: "VGA", withExtension: "ttf") else { return nil }
        _ = CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        guard let descriptor = (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first
        else { return nil }
        return CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String
    }()

    /// Registers every font file in `<resources>/Fonts` for this process. Safe to call more than once.
    static func register(bundle: Bundle = .main) {
        guard let folder = bundle.resourceURL?.appendingPathComponent("Fonts", isDirectory: true) else { return }
        let files =
            (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for url in files where ["woff2", "woff", "ttf", "otf"].contains(url.pathExtension.lowercased()) {
            var error: Unmanaged<CFError>?
            if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
                // Already registered through ATSApplicationFontsPath is the expected case; nothing to do.
                let code = error.map { CFErrorGetCode($0.takeRetainedValue()) } ?? 0
                Log.app.debug("Font not registered (code \(code, privacy: .public))")
            }
        }
    }
}
