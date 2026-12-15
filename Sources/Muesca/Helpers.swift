import AppKit
import CoreImage

/// Pantalla completa: una ventana normal que tapa toda la pantalla, barra de menu incluida.
enum Fullscreen {
    static func covers(_ windows: [CGRect], screen: CGRect) -> Bool {
        windows.contains { $0.width >= screen.width && $0.height >= screen.height }
    }

    /// Ventanas visibles de otras apps en la pantalla dada, en coordenadas de CoreGraphics.
    static func active(on screen: NSScreen) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return false }
        let mine = ProcessInfo.processInfo.processIdentifier
        let frames: [CGRect] = list.compactMap { info in
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowOwnerPID as String] as? Int32) != mine,
                  let bounds = info[kCGWindowBounds as String] as? [String: CGFloat] else { return nil }
            return CGRect(x: bounds["X"] ?? 0, y: bounds["Y"] ?? 0,
                          width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0)
        }
        // CoreGraphics mide desde arriba a la izquierda de la pantalla principal.
        let main = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let rect = CGRect(x: screen.frame.minX, y: main - screen.frame.maxY,
                          width: screen.frame.width, height: screen.frame.height)
        return covers(frames.filter { rect.intersects($0) }, screen: rect)
    }
}

enum ArtworkColor {
    private static let context = CIContext()
    private static let srgb = CGColorSpace(name: CGColorSpace.sRGB)

    static func average(of image: NSImage) -> NSColor? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let input = CIImage(cgImage: cg)
        guard let filter = CIFilter(name: "CIAreaAverage", parameters: [
            kCIInputImageKey: input, kCIInputExtentKey: CIVector(cgRect: input.extent)
        ]), let output = filter.outputImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(output, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8, colorSpace: srgb)
        return NSColor(srgbRed: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255,
                       blue: CGFloat(pixel[2]) / 255, alpha: 1)
    }

    /// Aclara los colores oscuros para que se lean sobre negro.
    static func readable(_ color: NSColor) -> NSColor {
        guard let c = color.usingColorSpace(.sRGB) else { return color }
        return NSColor(hue: c.hueComponent, saturation: c.saturationComponent,
                       brightness: max(c.brightnessComponent, 0.75), alpha: 1)
    }

    /// Caratula en miniatura para pintar las ondas. Lo muy oscuro se aclara sin cambiar de tono,
    /// para que se lea sobre negro; el resto queda igual.
    static func waves(of image: NSImage, side: Int = 24) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil), let srgb = srgb,
              let bitmap = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                     space: srgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let data = bitmap.data else { return nil }
        bitmap.interpolationQuality = .high
        bitmap.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
        let pixels = data.bindMemory(to: UInt8.self, capacity: side * side * 4)
        for start in stride(from: 0, to: side * side * 4, by: 4) {
            let lit = legible((0..<3).map { Double(pixels[start + $0]) / 255 })
            for part in 0..<3 { pixels[start + part] = UInt8((lit[part] * 255).rounded()) }
        }
        return bitmap.makeImage().map { NSImage(cgImage: $0, size: NSSize(width: side, height: side)) }
    }

    /// Sube un color hasta un brillo minimo. El negro no tiene tono propio, asi que tiende a gris.
    static func legible(_ color: [Double], floor: Double = 0.5) -> [Double] {
        let top = color.max() ?? 0
        guard top < floor else { return color }
        let trust = min(top / 0.2, 1)
        return color.map { part in
            let pure = top > 0 ? part / top : 1
            return floor * (pure * trust + (1 - trust))
        }
    }
}

/// Sonidos del sistema al bloquear y desbloquear.
enum Sounds {
    static func play(_ name: String, volume: Double) {
        let sound = NSSound(named: name)
        sound?.volume = Float(volume)
        sound?.play()
    }
}
