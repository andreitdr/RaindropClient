import CoreText
import SwiftUI

/// The app's spacing steps. Anything that needs a gap takes one of these.
enum Gap {
    static let xs: CGFloat = 4, s: CGFloat = 8, m: CGFloat = 12, l: CGFloat = 16, xl: CGFloat = 24
}

/// Corner radii, by what a thing is: the larger the surface, the rounder it is, so nested corners stay concentric.
enum Corner {
    /// The conversation's sheet.
    static let sheet: CGFloat = 18
    /// Cards and tiles.
    static let card: CGFloat = 14
    /// Buttons, fields and rows that can be selected.
    static let control: CGFloat = 10
    /// Small things inside a control.
    static let small: CGFloat = 6
}

extension Animation {
    /// Something answering the pointer.
    static let quick = Animation.easeOut(duration: 0.14)
    /// Something changing its shape or place.
    static let settle = Animation.easeOut(duration: 0.24)
}

extension Color {
    init(argb: UInt32) {
        func part(_ shift: UInt32) -> Double { Double(argb >> shift & 0xFF) / 255 }
        self.init(.sRGB, red: part(16), green: part(8), blue: part(0), opacity: part(24))
    }
}

/// `paint.accent` where a `Color` is wanted.
@dynamicMemberLookup
struct Colors {
    let paint: Paint

    subscript(dynamicMember color: KeyPath<Paint, UInt32>) -> Color {
        Color(argb: paint[keyPath: color])
    }
}

extension EnvironmentValues {
    @Entry var colors = Colors(paint: Paint())
}

/// Seven sizes on a scale of about 1.18, and three weights: regular to read, medium for controls, bold for names.
enum TextLook {
    case headline, title, titleSmall, bodyLarge, body, bodySmall, heading, label, labelSmall

    fileprivate var size: CGFloat {
        switch self {
        case .headline: 23
        case .title: 19
        case .bodyLarge: 15
        case .titleSmall, .body, .label: 14
        case .bodySmall, .heading: 12.5
        case .labelSmall: 11.5
        }
    }

    fileprivate var weight: CGFloat {
        switch self {
        case .headline, .title, .titleSmall, .heading: 700
        case .label, .labelSmall: 500
        case .bodyLarge, .body, .bodySmall: 400
        }
    }

    /// The space between two lines, looser the smaller the text.
    fileprivate var leading: CGFloat {
        switch self {
        case .headline, .title, .label: 0.05
        case .titleSmall, .bodySmall, .heading, .labelSmall: 0.13
        case .bodyLarge, .body: 0.18
        }
    }
}

/// Words that are not all drawn in one way, as one text: it can be selected, and breaks into lines, as one.
struct SpansText: View {
    let spans: [TextSpan]
    var look = TextLook.body
    @Environment(\.colors) private var colors
    @ScaledMetric private var scale: CGFloat = 1

    var body: some View {
        let size = (look.size * scale * 2).rounded() / 2
        let bold = Typeface.font(size: size, weight: 700, isPlace: false)
        spans.reduce(Text(verbatim: "")) { text, span in
            let part = Text(verbatim: span.text)
            return switch span.look {
            case .plain: Text("\(text)\(part)")
            case .bold: Text("\(text)\(part.font(bold))")
            case .mention: Text("\(text)\(part.font(bold).foregroundStyle(colors.accent))")
            case .mentionOfYou: Text("\(text)\(part.font(bold).foregroundStyle(colors.attention))")
            }
        }
        .type(look)
    }
}

extension CTFont {
    /// What is read, for the system's own text views.
    @MainActor static func body(scale: CGFloat) -> CTFont {
        let size = (TextLook.body.size * scale * 2).rounded() / 2
        return Typeface.drawn(size: size, weight: TextLook.body.weight, isPlace: false)
            ?? CTFontCreateUIFontForLanguage(.system, size, nil)!
    }
}

@MainActor
private enum Typeface {
    private static let url = Bundle(for: AppModel.self).url(forResource: "Commissioner", withExtension: "ttf")
    private static let descriptor = url
        .flatMap { CTFontManagerCreateFontDescriptorsFromURL($0 as CFURL) as? [CTFontDescriptor] }?.first
    private struct Cut: Hashable { let size, weight: CGFloat, isPlace: Bool }
    private static var made: [Cut: Font] = [:]

    static func font(size: CGFloat, weight: CGFloat, isPlace: Bool) -> Font {
        let cut = Cut(size: size, weight: weight, isPlace: isPlace)
        if let font = made[cut] { return font }
        guard let drawn = drawn(size: size, weight: weight, isPlace: isPlace) else { return .system(size: size) }
        let font = Font(drawn)
        made[cut] = font
        return font
    }

    static func drawn(size: CGFloat, weight: CGFloat, isPlace: Bool) -> CTFont? {
        guard let descriptor else { return nil }
        var axes = [tag("wght"): weight]
        if isPlace {
            axes[tag("FLAR")] = 100
            axes[tag("VOLM")] = 60
        }
        let varied = CTFontDescriptorCreateCopyWithAttributes(
            descriptor, [kCTFontVariationAttribute: axes] as CFDictionary
        )
        return CTFontCreateWithFontDescriptor(varied, size, nil)
    }

    private static func tag(_ name: String) -> UInt32 {
        name.utf8.reduce(0) { $0 << 8 | UInt32($1) }
    }
}

private struct Typed: ViewModifier {
    let look: TextLook
    let isPlace: Bool
    /// Follows the size of text that the person has set in the system.
    @ScaledMetric private var scale: CGFloat = 1

    func body(content: Content) -> some View {
        let size = (look.size * scale * 2).rounded() / 2
        content
            .font(Typeface.font(size: size, weight: look.weight, isPlace: isPlace))
            .lineSpacing(size * look.leading)
            .tracking(isPlace ? -0.2 : 0)
    }
}

extension View {
    func type(_ look: TextLook) -> some View {
        modifier(Typed(look: look, isPlace: false))
    }

    /// The flared cut of the typeface, for the names of places: a server, a channel, a page. Everything else is in the
    /// plain cut, so a flare always says "this is where you are".
    func place(_ look: TextLook) -> some View {
        modifier(Typed(look: look, isPlace: true))
    }
}
