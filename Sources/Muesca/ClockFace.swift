import AppKit
import SwiftUI

/// Tipo de letra de la hora. Es el que se elige en Ajustes del Sistema para la pantalla bloqueada.
struct ClockFace: Equatable {
    enum Style: String, CaseIterable { case soft, rounded, stencil, newYork, slab, rail }

    var style = Style.soft
    /// Grosor en la escala de las fuentes variables, de 1 a 1000.
    var weight = 681.0

    /// Lee la eleccion guardada por macOS. Si cambia de formato queda la letra normal.
    static func read(_ value: (String) -> Any?) -> ClockFace {
        var face = ClockFace()
        if let name = value("ClockFontIdentifier") as? String, let style = Style(rawValue: name) { face.style = style }
        // El grosor llega como numero o como texto.
        if let weight = (value("ClockFontWeight") as? NSNumber)?.doubleValue ?? (value("ClockFontWeight") as? String).flatMap(Double.init) {
            face.weight = min(max(weight, 1), 1000)
        }
        return face
    }

    static var current: ClockFace {
        let domain = "com.apple.loginwindow" as CFString
        CFPreferencesAppSynchronize(domain)
        return read { CFPreferencesCopyAppValue($0 as CFString, domain) }
    }

    private var fontName: String {
        switch style {
        case .soft: return ".SFSoftNumeric-Regular"
        case .rounded: return ".SFRoundedNumeric-Regular"
        case .stencil: return ".SFStencilNumeric-Regular"
        case .newYork: return ".NewYorkSoftNumeric-Regular"
        case .slab: return ".ADTSlabSoftNumeric-Regular"
        case .rail: return ".SFRailRoundedNumeric-Regular"
        }
    }

    /// Las fuentes de la hora solo traen numeros, asi que la fecha usa la mas parecida.
    private var design: Font.Design {
        switch style {
        case .newYork, .slab: return .serif
        case .rounded, .rail: return .rounded
        case .soft, .stencil: return .default
        }
    }

    func dateFont(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold, design: design) }

    func timeFont(_ size: CGFloat) -> Font {
        guard let base = Self.faces[fontName] else {
            return .system(size: size, weight: .bold, design: design)
        }
        let axes = CTFontCopyVariationAxes(CTFontCreateWithFontDescriptor(base, size, nil)) as? [[CFString: Any]] ?? []
        var variation: [NSNumber: NSNumber] = [:]
        for axis in axes {
            guard let id = axis[kCTFontVariationAxisIdentifierKey] as? NSNumber,
                  let low = axis[kCTFontVariationAxisMinimumValueKey] as? Double,
                  let high = axis[kCTFontVariationAxisMaximumValueKey] as? Double else { continue }
            switch id.intValue {
            case Self.weightAxis: variation[id] = NSNumber(value: min(max(weight, low), high))
            case Self.softAxis: variation[id] = NSNumber(value: high)
            default: break
            }
        }
        let descriptor = CTFontDescriptorCreateCopyWithAttributes(base, [kCTFontVariationAttribute: variation] as CFDictionary)
        return Font(CTFontCreateWithFontDescriptor(descriptor, size, nil))
    }

    var isAvailable: Bool { Self.faces[fontName] != nil }

    private static let weightAxis = 0x7767_6874 // wght
    private static let softAxis = 0x534F_4654 // SOFT
    /// Fuentes de numeros de macOS. Vacio si una version futura las cambia de lugar.
    private static let faces: [String: CTFontDescriptor] = {
        let url = URL(fileURLWithPath: "/System/Library/Fonts/ADTNumeric.ttc") as CFURL
        let found = CTFontManagerCreateFontDescriptorsFromURL(url) as? [CTFontDescriptor] ?? []
        return Dictionary(found.compactMap { face in
            (CTFontDescriptorCopyAttribute(face, kCTFontNameAttribute) as? String).map { ($0, face) }
        }, uniquingKeysWith: { first, _ in first })
    }()
}
