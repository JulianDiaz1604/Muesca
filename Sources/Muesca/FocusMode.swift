import AppKit
import SwiftUI
import ApplicationServices

extension FocusMode {
    /// La version de macOS puede no tener el icono.
    var availableSymbol: String {
        NSImage(systemSymbolName: symbol, accessibilityDescription: nil) == nil ? "moon.fill" : symbol
    }

    /// Nombre de los modos que trae macOS. Los propios muestran solo su icono.
    var title: String? {
        let names = ["default": "No molestar", "work": "Trabajo", "personal-time": "Personal", "sleep": "Descanso",
                     "driving": "Conducir", "fitness": "Ejercicio", "workout": "Ejercicio", "gaming": "Juegos",
                     "mindfulness": "Mindfulness", "reading": "Lectura", "reduce-interruptions": "Menos interrupciones"]
        return names.first { id.hasSuffix("." + $0.key) || id.hasSuffix("." + $0.key + "-mode") }?.value
    }

    var tint: Color {
        let colors: [String: NSColor] = [
            "systemRedColor": .systemRed, "systemOrangeColor": .systemOrange, "systemYellowColor": .systemYellow,
            "systemGreenColor": .systemGreen, "systemMintColor": .systemMint, "systemTealColor": .systemTeal,
            "systemCyanColor": .systemCyan, "systemBlueColor": .systemBlue, "systemIndigoColor": .systemIndigo,
            "systemPurpleColor": .systemPurple, "systemPinkColor": .systemPink, "systemBrownColor": .systemBrown,
            "systemGrayColor": .systemGray,
        ]
        return Color(nsColor: colors[color] ?? .systemIndigo)
    }
}

/// Dice si ya habia un modo de concentracion activo al abrir Muesca: el registro solo trae los
/// cambios nuevos. Mira si el icono esta en la barra de menu. Requiere permiso de Accesibilidad.
enum FocusIcon {
    static func isActive(in identifiers: [String]) -> Bool {
        identifiers.contains { $0.lowercased().contains("focus") }
    }

    static func isVisible() -> Bool {
        AXIsProcessTrusted() && isActive(in: menuBarItems())
    }

    private static func menuBarItems() -> [String] {
        // Segun la version de macOS, los iconos son de uno o del otro.
        var items: [String] = []
        for bundle in ["com.apple.MenuBarAgent", "com.apple.controlcenter"] {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundle) {
                let element = AXUIElementCreateApplication(app.processIdentifier)
                AXUIElementSetMessagingTimeout(element, 0.5)
                guard let bar: AXUIElement = attribute(element, "AXExtrasMenuBar") else { continue }
                for child in children(bar) {
                    items += ([child] + children(child)).compactMap { attribute($0, "AXIdentifier") }
                }
            }
        }
        return items
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        attribute(element, "AXChildren") ?? []
    }

    private static func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? T
    }
}
