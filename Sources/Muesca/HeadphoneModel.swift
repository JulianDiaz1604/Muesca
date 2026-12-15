import AppKit
import SceneKit
import SwiftUI

/// Audifonos en 3D. Los Pro y los Max vienen dibujados en Resources, de modelos con licencia (ver CREDITS.md);
/// el resto son modelos propios, armados con formas simples.
enum HeadphoneModel: String, CaseIterable {
    case buds = "airpods", proBuds = "airpodspro", maxCups = "airpodsmax", roundCups = "headphones"

    /// Nulo para lo que no son audifonos, como un parlante.
    init?(symbol: String?) {
        guard let symbol = symbol, let model = HeadphoneModel(rawValue: symbol) else { return nil }
        self = model
    }

    private static let white = NSColor(white: 0.93, alpha: 1)
    private static let dark = NSColor(white: 0.16, alpha: 1)

    private static func material(_ color: NSColor, metal: Bool = false) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .blinn
        m.diffuse.contents = color
        m.specular.contents = NSColor(white: metal ? 0.9 : 0.5, alpha: 1)
        m.shininess = metal ? 0.6 : 0.35
        return m
    }

    private static func node(_ geometry: SCNGeometry, _ color: NSColor, metal: Bool = false, at position: SCNVector3 = SCNVector3Zero) -> SCNNode {
        geometry.materials = [material(color, metal: metal)]
        let n = SCNNode(geometry: geometry)
        n.position = position
        return n
    }

    /// Un auricular derecho. El izquierdo es su espejo.
    private static func bud() -> SCNNode {
        let root = SCNNode()
        let head = node(SCNSphere(radius: 0.4), white, at: SCNVector3(0, 0.42, 0))
        head.scale = SCNVector3(1, 0.95, 0.9)
        root.addChildNode(head)
        let length: CGFloat = 1.25
        root.addChildNode(node(SCNCapsule(capRadius: 0.15, height: length), white, at: SCNVector3(0.2, 0.45 - length / 2, 0)))
        root.addChildNode(node(SCNCylinder(radius: 0.1, height: 0.03), dark, at: SCNVector3(0.2, 0.445 - length, 0)))
        // Rejilla de afuera.
        let vent = node(SCNCapsule(capRadius: 0.06, height: 0.26), dark, at: SCNVector3(0.17, 0.5, 0.3))
        vent.eulerAngles = SCNVector3(0.35, 0, 0.5)
        root.addChildNode(vent)
        // Salida del sonido, hacia el oido.
        let tip = SCNNode()
        tip.position = SCNVector3(-0.36, 0.46, 0)
        tip.eulerAngles = SCNVector3(0, 0, CGFloat.pi / 2 + 0.25)
        tip.addChildNode(node(SCNCapsule(capRadius: 0.13, height: 0.3), dark))
        root.addChildNode(tip)
        return root
    }

    private static func pair() -> SCNNode {
        let root = SCNNode()
        for side in [CGFloat(1), -1] {
            let holder = SCNNode()
            holder.addChildNode(bud())
            holder.scale = SCNVector3(side, 1, 1)
            holder.position = SCNVector3(side * 0.69, 0.08, 0)
            root.addChildNode(holder)
        }
        return root
    }

    private static func cups() -> SCNNode {
        let root = SCNNode()
        let shell = NSColor(white: 0.58, alpha: 1)
        let soft = NSColor(white: 0.34, alpha: 1)
        // Vincha: media vuelta de un aro.
        let arc = NSBezierPath()
        arc.appendArc(withCenter: .zero, radius: 0.92, startAngle: 0, endAngle: 180)
        arc.appendArc(withCenter: .zero, radius: 0.78, startAngle: 180, endAngle: 0, clockwise: true)
        arc.close()
        arc.flatness = 0.01
        let band = SCNShape(path: arc, extrusionDepth: 0.24)
        band.chamferRadius = 0.035
        root.addChildNode(node(band, soft, at: SCNVector3(0, 0.15, 0)))

        let size: CGFloat = 0.84
        let outline = NSBezierPath(ovalIn: NSRect(x: -size / 2, y: -size / 2, width: size, height: size))
        outline.flatness = 0.005
        for side in [CGFloat(1), -1] {
            let cup = SCNNode()
            cup.position = SCNVector3(side * 0.86, -0.38, 0)
            let body = SCNShape(path: outline, extrusionDepth: 0.26)
            body.chamferRadius = 0.09
            cup.addChildNode(node(body, shell, metal: true, at: SCNVector3(0, 0, 0.05)))
            let cushion = SCNShape(path: outline, extrusionDepth: 0.2)
            cushion.chamferRadius = 0.08
            cup.addChildNode(node(cushion, soft, at: SCNVector3(0, 0, -0.16)))
            // El eje z de la copa apunta hacia afuera.
            cup.eulerAngles = SCNVector3(0, side * .pi / 2, 0)
            root.addChildNode(cup)
            root.addChildNode(node(SCNCylinder(radius: 0.045, height: 0.5), NSColor(white: 0.75, alpha: 1), metal: true, at: SCNVector3(side * 0.875, 0.1, 0)))
        }
        root.position = SCNVector3(0, -0.12, 0)
        return root
    }

    private func scene() -> (SCNScene, SCNNode)? {
        let scene = SCNScene()
        let turn = SCNNode()
        switch self {
        case .buds: turn.addChildNode(Self.pair())
        case .roundCups: turn.addChildNode(Self.cups())
        case .proBuds, .maxCups: return nil
        }
        scene.rootNode.addChildNode(turn)

        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.usesOrthographicProjection = true
        camera.camera?.orthographicScale = 1.2
        camera.position = SCNVector3(0, 1.1, 5)
        camera.look(at: SCNVector3Zero)
        scene.rootNode.addChildNode(camera)
        for (type, level, position) in [(SCNLight.LightType.ambient, 380.0, SCNVector3Zero), (.directional, 750, SCNVector3(-2, 4, 4)), (.directional, 260, SCNVector3(3, 0, -2))] {
            let light = SCNNode()
            light.light = SCNLight()
            light.light?.type = type
            light.light?.intensity = level
            light.position = position
            if type == .directional { light.look(at: SCNVector3Zero) }
            scene.rootNode.addChildNode(light)
        }
        return (scene, turn)
    }

    private static let side = 120, columns = 12, rows = 6

    /// Una vuelta completa, ya dibujada. Asi mostrarla cuesta lo mismo que una imagen.
    func frames(in folder: URL? = Bundle.main.resourceURL) -> [CGImage] {
        guard let (scene, turn) = scene() else { return sheet(in: folder) }
        guard let device = MTLCreateSystemDefaultDevice() else { return [] }
        let renderer = SCNRenderer(device: device, options: nil)
        let count = Self.columns * Self.rows
        scene.background.contents = NSColor.clear
        renderer.scene = scene
        return (0..<count).compactMap { i in
            SCNTransaction.begin()
            SCNTransaction.disableActions = true
            turn.eulerAngles.y = CGFloat(i) / CGFloat(count) * 2 * .pi
            SCNTransaction.commit()
            SCNTransaction.flush()
            return renderer.snapshot(atTime: 0, with: CGSize(width: Self.side, height: Self.side), antialiasingMode: .multisampling4X)
                .cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
    }
}

extension HeadphoneModel {
    /// Corta la hoja con todas las posiciones. Vacio si falta el archivo, y entonces queda el icono plano.
    private func sheet(in folder: URL?) -> [CGImage] {
        guard let url = folder?.appendingPathComponent("\(rawValue).png"), let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return [] }
        return (0..<Self.columns * Self.rows).compactMap {
            image.cropping(to: CGRect(x: $0 % Self.columns * Self.side, y: $0 / Self.columns * Self.side, width: Self.side, height: Self.side))
        }
    }
}

/// Vueltas ya dibujadas. Se arman la primera vez que hacen falta, fuera del hilo principal.
final class HeadphoneFrames: ObservableObject {
    static let shared = HeadphoneFrames()
    @Published private(set) var ready: [HeadphoneModel: [CGImage]] = [:]
    private var working = Set<HeadphoneModel>()
    private let queue = DispatchQueue(label: "muesca.headphones.3d", qos: .userInitiated)

    func load(_ model: HeadphoneModel) {
        guard ready[model] == nil, working.insert(model).inserted else { return }
        queue.async { [weak self] in
            let frames = model.frames()
            DispatchQueue.main.async { self?.ready[model] = frames }
        }
    }
}

/// Audifonos girando. Mientras se dibujan, o si no se puede, queda el icono plano.
struct SpinningHeadphones: View {
    let model: HeadphoneModel
    let size: CGFloat
    /// Segundos que tarda una vuelta.
    var turn = 4.0
    @ObservedObject private var store = HeadphoneFrames.shared
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack {
            if let frames = store.ready[model], !frames.isEmpty {
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: still)) { context in
                    let phase = (context.date.timeIntervalSinceReferenceDate / turn).truncatingRemainder(dividingBy: 1)
                    Image(decorative: frames[still ? 6 : Int(phase * Double(frames.count)) % frames.count], scale: 1)
                        .resizable().interpolation(.high)
                }
                .transition(.opacity)
            } else {
                Image(systemName: model.rawValue).font(.system(size: size * 0.57, weight: .medium)).transition(.opacity)
            }
        }
        .frame(width: size, height: size)
        .animation(.easeOut(duration: 0.25), value: store.ready[model] == nil)
        .onAppear { store.load(model) }
    }
}
