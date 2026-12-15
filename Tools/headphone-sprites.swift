// Dibuja las vueltas de los audifonos que usan modelos de terceros (ver CREDITS.md) en Resources/.
// Uso: swift Tools/headphone-sprites.swift AirPods_Pro.usdz Airpods_MAX.usdz
import CoreImage
import SceneKit

let side = 120, columns = 12, rows = 6

/// Estudio de fotos simple: claro arriba, con dos luces.
func studio() -> NSImage {
    NSImage(size: NSSize(width: 512, height: 256), flipped: false) { r in
        NSGradient(colors: [NSColor(white: 0.18, alpha: 1), NSColor(white: 0.42, alpha: 1), NSColor(white: 0.85, alpha: 1)])!.draw(in: r, angle: 90)
        NSColor.white.setFill()
        for x in [60.0, 330.0] { NSBezierPath(roundedRect: NSRect(x: x, y: 150, width: 110, height: 60), xRadius: 20, yRadius: 20).fill() }
        return true
    }
}

func model(_ path: String, light: CGFloat, keep: (String) -> Bool) throws -> (SCNScene, SCNNode) {
    let source = try SCNScene(url: URL(fileURLWithPath: path))
    let scene = SCNScene(), turn = SCNNode(), parts = SCNNode(), holder = SCNNode()
    var low = SIMD3<Float>(repeating: .infinity), high = -low
    source.rootNode.enumerateHierarchy { node, _ in
        guard let geometry = node.geometry, keep(node.name ?? "") else { return }
        let part = SCNNode(geometry: geometry)
        part.transform = node.worldTransform
        parts.addChildNode(part)
        for v in geometry.sources(for: .vertex) {
            v.data.withUnsafeBytes { raw in
                for i in 0..<v.vectorCount {
                    let at = v.dataOffset + i * v.dataStride
                    let p = SIMD3<Float>(raw.loadUnaligned(fromByteOffset: at, as: Float.self), raw.loadUnaligned(fromByteOffset: at + 4, as: Float.self),
                                         raw.loadUnaligned(fromByteOffset: at + 8, as: Float.self))
                    let world = part.simdConvertPosition(p, to: nil)
                    low = min(low, world)
                    high = max(high, world)
                }
            }
        }
    }
    parts.simdPosition = -(low + high) / 2
    holder.simdScale = SIMD3(repeating: 2.3 / (high - low).max())
    holder.addChildNode(parts)
    turn.addChildNode(holder)
    scene.rootNode.addChildNode(turn)

    let camera = SCNNode()
    camera.camera = SCNCamera()
    camera.camera!.usesOrthographicProjection = true
    camera.camera!.orthographicScale = 1.25
    camera.position = SCNVector3(0, 1.1, 5)
    camera.look(at: SCNVector3Zero)
    scene.rootNode.addChildNode(camera)
    let sun = SCNNode()
    sun.light = SCNLight()
    sun.light!.type = .directional
    sun.light!.intensity = 450
    sun.position = SCNVector3(-2, 4, 4)
    sun.look(at: SCNVector3Zero)
    scene.rootNode.addChildNode(sun)
    scene.lightingEnvironment.contents = studio()
    scene.lightingEnvironment.intensity = light
    scene.background.contents = NSColor.clear
    return (scene, turn)
}

func save(_ pair: (SCNScene, SCNNode), to name: String, silver: Bool = false) throws {
    let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice()!, options: nil)
    renderer.scene = pair.0
    let sheet = CGContext(data: nil, width: side * columns, height: side * rows, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    for i in 0..<columns * rows {
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        pair.1.eulerAngles.y = CGFloat(i) / CGFloat(columns * rows) * 2 * .pi
        SCNTransaction.commit()
        SCNTransaction.flush()
        var image = renderer.snapshot(atTime: 0, with: CGSize(width: side, height: side), antialiasingMode: .multisampling4X)
            .cgImage(forProposedRect: nil, context: nil, hints: nil)!
        if silver {
            let input = CIImage(cgImage: image)
            let output = input.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
                .applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 2.1])
                .applyingFilter("CIGammaAdjust", parameters: ["inputPower": 0.8])
            image = CIContext().createCGImage(output, from: input.extent)!
        }
        // La primera fila va arriba.
        sheet.draw(image, in: CGRect(x: i % columns * side, y: (rows - 1 - i / columns) * side, width: side, height: side))
    }
    let data = NSBitmapImageRep(cgImage: sheet.makeImage()!).representation(using: .png, properties: [:])!
    try data.write(to: URL(fileURLWithPath: "Resources/\(name).png"))
    print(name, data.count / 1024, "KB")
}

// El modelo de los Pro trae el estuche, que aqui no se usa.
let box = ["Boole", "Subdivision", "Cylinder_1", "Cylinder_2"]
try save(model(CommandLine.arguments[1], light: 1.05) { name in !box.contains { name.hasPrefix($0) } }, to: "airpodspro")
try save(model(CommandLine.arguments[2], light: 2.6) { _ in true }, to: "airpodsmax", silver: true)
