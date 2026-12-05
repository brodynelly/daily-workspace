import AppKit
import SwiftUI

/// Draws `QuickPanelNoteMarkdown` spans as attributes on the popup's text storage: larger semibold headings with
/// dimmed `#`s, emphasis with dimmed marks, blue links, list marks, checkboxes, quotes and mono code. It changes
/// attributes only; the characters are never touched. Sizes come from `PanelText` roles.
@MainActor
enum QuickPanelNoteStyler {
    /// Ranges the text view draws behind the text (code block fills and quote bars), and where fenced code and
    /// front matter start and end.
    struct Decorations: Equatable {
        var codeBlocks: [NSRange] = []
        var quotes: [NSRange] = []
        /// Fence lines, and the front matter whole: an edit touching one restyles the whole note.
        var delimiters: [NSRange] = []
    }

    static let bodyFont = PanelText.body.nsFont()
    static let codeFont = PanelText.code.nsFont()
    static let text = NSColor(PascalInk.primary)
    static let heading = NSColor(PascalInk.title)
    static let quiet = NSColor(PascalInk.secondary)
    static let marker = NSColor(PascalInk.tertiary)
    static let accent = NSColor(PascalInk.cyan)
    static let codeFill = NSColor(PascalInk.header)
    static let blockFill = NSColor(PascalInk.pane)
    /// Extra space between wrapped lines and after each paragraph.
    static let lineSpacing: CGFloat = 3
    static let paragraphSpacing: CGFloat = 4
    /// Inset of quote and code-block text from the column edge, leaving room for the bar and the fill.
    static let blockIndent: CGFloat = 12

    /// `#` is `PanelText.search`, `##` `.title`, deeper levels `.headline`: all semibold.
    static func headingFont(level: Int) -> NSFont {
        switch level {
        case 1: PanelText.search.nsFont(weight: .semibold)
        case 2: PanelText.title.nsFont(weight: .semibold)
        default: PanelText.headline.nsFont(weight: .semibold)
        }
    }

    static let paragraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        style.paragraphSpacing = paragraphSpacing
        return style
    }()

    private static let headingParagraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        style.paragraphSpacing = paragraphSpacing
        style.paragraphSpacingBefore = paragraphSpacing * 2
        return style
    }()

    private static let blockParagraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        style.firstLineHeadIndent = blockIndent
        style.headIndent = blockIndent
        style.tailIndent = -blockIndent
        return style
    }()

    static var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: bodyFont, .foregroundColor: text, .paragraphStyle: paragraph]
    }

    private static var codeBlockAttributes: [NSAttributedString.Key: Any] {
        [.font: codeFont, .foregroundColor: text, .paragraphStyle: blockParagraph]
    }

    /// Restyles all of `storage`. Returns what the view draws behind the text.
    @discardableResult
    static func apply(to storage: NSTextStorage) -> Decorations {
        var decorations = Decorations()
        storage.beginEditing()
        style(
            QuickPanelNoteMarkdown.spans(in: storage.string), in: storage,
            range: NSRange(location: 0, length: storage.length), into: &decorations)
        storage.endEditing()
        return decorations
    }

    /// After one edit (`edited`, its range in the new text, changing the length by `delta`), restyles only the lines
    /// it touched and carries `previous` over for the rest, so a keystroke costs the same in a long note. An edit
    /// that touches a fence or the front matter, or makes a line that could open or close one, restyles everything.
    @discardableResult
    static func apply(to storage: NSTextStorage, edited: NSRange, delta: Int, previous: Decorations) -> Decorations {
        let source = storage.string as NSString
        let oldEdit = NSRange(location: edited.location, length: edited.length - delta)
        guard NSMaxRange(edited) <= source.length, oldEdit.length >= 0,
            !previous.delimiters.contains(where: { touches($0, oldEdit) })
        else { return apply(to: storage) }
        let lines = source.lineRange(for: edited)
        guard var decorations = carried(previous, around: lines, delta: delta), !hasDelimiter(in: lines, of: source)
        else { return apply(to: storage) }
        storage.beginEditing()
        if decorations.codeBlocks.contains(where: {
            $0.location <= lines.location && NSMaxRange($0) >= NSMaxRange(lines)
        }) {
            storage.setAttributes(baseAttributes, range: lines)
            storage.addAttributes(codeBlockAttributes, range: lines)
        } else {
            let spans = QuickPanelNoteMarkdown.spans(in: source.substring(with: lines)).map { span in
                QuickPanelNoteMarkdown.Span(
                    kind: span.kind,
                    range: NSRange(location: span.range.location + lines.location, length: span.range.length))
            }
            style(spans, in: storage, range: lines, into: &decorations)
            decorations.quotes.sort { $0.location < $1.location }
        }
        storage.endEditing()
        return decorations
    }

    /// `previous` moved past the edited `lines` (new text): ranges before them stay, ranges after them move by
    /// `delta`, quotes on them are dropped to be found again and a code block holding them grows by `delta`. Nil
    /// when a range overlaps them any other way. Every range before the lines ends before a line break, so only an
    /// unclosed block running to the end can reach their start, and it grows.
    private static func carried(_ previous: Decorations, around lines: NSRange, delta: Int) -> Decorations? {
        let old = NSRange(location: lines.location, length: lines.length - delta)
        func moved(_ range: NSRange) -> NSRange? {
            if NSMaxRange(range) < old.location { return range }
            if range.location >= NSMaxRange(old) {
                return NSRange(location: range.location + delta, length: range.length)
            }
            return nil
        }
        var decorations = Decorations()
        for block in previous.codeBlocks {
            if let block = moved(block) {
                decorations.codeBlocks.append(block)
            } else if block.location <= old.location, NSMaxRange(block) >= NSMaxRange(old) {
                decorations.codeBlocks.append(NSRange(location: block.location, length: block.length + delta))
            } else {
                return nil
            }
        }
        decorations.quotes = previous.quotes.compactMap(moved)
        decorations.delimiters = previous.delimiters.compactMap(moved)
        return decorations.delimiters.count == previous.delimiters.count ? decorations : nil
    }

    /// Whether `range` and `edit` overlap or meet: typing at the end of a fence line changes that fence.
    private static func touches(_ range: NSRange, _ edit: NSRange) -> Bool {
        edit.location <= NSMaxRange(range) && range.location <= NSMaxRange(edit)
    }

    private static func hasDelimiter(in lines: NSRange, of source: NSString) -> Bool {
        var location = lines.location
        while location < NSMaxRange(lines) {
            let line = QuickPanelNoteLine.at(location, in: source)
            if QuickPanelNoteMarkdown.mayDelimitBlock(source.substring(with: line.contents)) { return true }
            guard line.end > location else { break }
            location = line.end
        }
        return false
    }

    /// Resets `range` to the body style, then draws `spans` (all inside it) on it.
    private static func style(
        _ spans: [QuickPanelNoteMarkdown.Span], in storage: NSTextStorage, range: NSRange,
        into decorations: inout Decorations
    ) {
        storage.setAttributes(baseAttributes, range: range)
        // Block styles first, so inline marks inside a heading or quote convert its font rather than reset it.
        for span in spans {
            switch span.kind {
            case .heading(let level):
                storage.addAttributes(
                    [.font: headingFont(level: level), .foregroundColor: heading, .paragraphStyle: headingParagraph],
                    range: span.range)
            case .quote:
                storage.addAttributes([.foregroundColor: quiet, .paragraphStyle: blockParagraph], range: span.range)
                decorations.quotes.append(span.range)
            case .codeBlock:
                storage.addAttributes(codeBlockAttributes, range: span.range)
                decorations.codeBlocks.append(span.range)
            case .frontMatter:
                storage.addAttributes([.font: codeFont, .foregroundColor: quiet], range: span.range)
                decorations.delimiters.append(span.range)
            case .fence:
                decorations.delimiters.append(span.range)
            default:
                continue
            }
        }
        for span in spans { styleInline(span, in: storage) }
    }

    private static func styleInline(_ span: QuickPanelNoteMarkdown.Span, in storage: NSTextStorage) {
        switch span.kind {
        case .marker, .fence, .divider, .url:
            storage.addAttribute(.foregroundColor, value: marker, range: span.range)
        case .bold:
            convert(span.range, in: storage, to: .boldFontMask)
        case .italic:
            convert(span.range, in: storage, to: .italicFontMask)
        case .strike:
            storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: span.range)
        case .code:
            storage.addAttributes([.font: codeFont, .backgroundColor: codeFill], range: span.range)
        case .link:
            storage.addAttribute(.foregroundColor, value: accent, range: span.range)
        case .bullet:
            storage.addAttribute(.foregroundColor, value: quiet, range: span.range)
        case .checkbox:
            storage.addAttributes([.foregroundColor: accent, .cursor: NSCursor.pointingHand], range: span.range)
        case .done:
            storage.addAttributes(
                [.foregroundColor: quiet, .strikethroughStyle: NSUnderlineStyle.single.rawValue], range: span.range)
        case .heading, .quote, .codeBlock, .frontMatter:
            break
        }
    }

    /// Adds a trait to whatever font each run already has (a heading stays heading-sized when bold).
    private static func convert(_ range: NSRange, in storage: NSTextStorage, to trait: NSFontTraitMask) {
        storage.enumerateAttribute(.font, in: range) { value, run, _ in
            let font = value as? NSFont ?? bodyFont
            storage.addAttribute(.font, value: NSFontManager.shared.convert(font, toHaveTrait: trait), range: run)
        }
    }
}
