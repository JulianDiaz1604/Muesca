import SwiftUI

/// Persona con un arco que dice cuanto sonido de afuera pasa: continuo lo bloquea, con puntos lo deja pasar.
struct ListeningIcon: View {
    let mode: ListeningMode

    var body: some View {
        Canvas { context, _ in
            let color = GraphicsContext.Shading.color(.white.opacity(0.95))
            context.fill(Path(ellipseIn: CGRect(x: 3.75, y: 3.9, width: 6.9, height: 7.7)), with: color)

            var shoulders = Path()
            shoulders.move(to: CGPoint(x: 0.8, y: 19.4))
            shoulders.addQuadCurve(to: CGPoint(x: 0, y: 18.4), control: CGPoint(x: 0, y: 19.4))
            shoulders.addCurve(to: CGPoint(x: 7.2, y: 12.9), control1: CGPoint(x: 0, y: 15.6), control2: CGPoint(x: 3.2, y: 12.9))
            shoulders.addCurve(to: CGPoint(x: 14.4, y: 18.4), control1: CGPoint(x: 11.2, y: 12.9), control2: CGPoint(x: 14.4, y: 15.6))
            shoulders.addQuadCurve(to: CGPoint(x: 13.6, y: 19.4), control: CGPoint(x: 14.4, y: 19.4))
            shoulders.closeSubpath()
            context.fill(shoulders, with: color)

            switch mode {
            case .off: break
            case .cancellation, .adaptive:
                var arc = Path()
                arc.addLines((0...40).map { point(Double($0) / 40, width: 6.5, height: 7.1) })
                context.stroke(arc, with: color, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
            case .transparency:
                for i in 0...10 {
                    let p = point(Double(i) / 10, width: 5.9, height: 6.25)
                    context.fill(Path(ellipseIn: CGRect(x: p.x - 1, y: p.y - 1, width: 2, height: 2)), with: color)
                }
            }
        }
        .frame(width: 14.4, height: 19.4)
    }

    /// Punto del arco alrededor de la cabeza, de 0 (abajo a la izquierda) a 1 (abajo a la derecha).
    private func point(_ part: Double, width: Double, height: Double) -> CGPoint {
        let angle = (-217 + 254 * part) * .pi / 180
        return CGPoint(x: 7.2 + width * cos(angle), y: 7.8 + height * sin(angle))
    }
}
