import SwiftUI

struct SketchGrid {
    let origin: CGPoint
    let scale: Double

    init(size: CGSize, u: Double, v: Double, width: Double, height: Double) {
        origin = CGPoint(x: size.width / 2, y: size.height / 2)
        scale = max(0.0001, min(size.width / (2 * (abs(u) + width) + 12),
                                size.height / (2 * (abs(v) + height) + 12)))
    }

    func draw(in context: inout GraphicsContext, size: CGSize, step: Double) {
        let spacing = step * scale
        var lines = Path()
        for x in stride(from: origin.x.truncatingRemainder(dividingBy: spacing),
                        through: size.width, by: spacing) {
            lines.move(to: CGPoint(x: x, y: 0))
            lines.addLine(to: CGPoint(x: x, y: size.height))
        }
        for y in stride(from: origin.y.truncatingRemainder(dividingBy: spacing),
                        through: size.height, by: spacing) {
            lines.move(to: CGPoint(x: 0, y: y))
            lines.addLine(to: CGPoint(x: size.width, y: y))
        }
        context.stroke(lines, with: .color(.secondary.opacity(0.15)))
        var axes = Path()
        axes.move(to: CGPoint(x: 0, y: origin.y))
        axes.addLine(to: CGPoint(x: size.width, y: origin.y))
        axes.move(to: CGPoint(x: origin.x, y: 0))
        axes.addLine(to: CGPoint(x: origin.x, y: size.height))
        context.stroke(axes, with: .color(.secondary.opacity(0.55)))
    }

    func point(u: Double, v: Double) -> CGPoint {
        CGPoint(x: origin.x + u * scale, y: origin.y - v * scale)
    }

    func position(at point: CGPoint, step: Double) -> (Double, Double) {
        let u = (point.x - origin.x) / scale
        let v = (origin.y - point.y) / scale
        guard step > 0 else { return (u, v) }
        return ((u / step).rounded() * step, (v / step).rounded() * step)
    }

    static func readableStep(for span: Double) -> Double {
        guard span.isFinite, span > 0 else { return 1 }
        let power = pow(10, floor(log10(span)))
        return ([1.0, 2, 5, 10].first { $0 * power >= span } ?? 10) * power
    }
}

struct SketchCanvas: View {
    let plane: Plane
    let circle: Bool
    let u: Double
    let v: Double
    let width: Double
    let length: Double
    var ellipseRadiusV: Double? = nil
    let place: (Double, Double) -> Void
    @State private var snap = true

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let w = circle ? width * 2 : width
            let h = circle ? 2 * (ellipseRadiusV ?? width) : length
            if [u, v, w, h].allSatisfy(\.isFinite), w > 0, h > 0 {
                let grid = SketchGrid(size: size, u: u, v: v, width: w, height: h)
                let step = SketchGrid.readableStep(for: 12 / grid.scale)
                Canvas { context, size in
                    grid.draw(in: &context, size: size, step: step)
                    let corner = grid.point(u: circle ? u - width : u, v: circle ? v + h/2 : v + h)
                    let bounds = CGRect(origin: corner, size: CGSize(width: w * grid.scale, height: h * grid.scale))
                    let profile = circle ? Path(ellipseIn: bounds) : Path(bounds)
                    context.fill(profile, with: .color(.accentColor.opacity(0.15)))
                    context.stroke(profile, with: .color(.accentColor), lineWidth: 2)
                }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { tap in
                    let (u, v) = grid.position(at: tap.location, step: snap ? step : 0)
                    place(u, v)
                })
                .overlay(alignment: .bottomLeading) {
                    Text("\(plane.title) · \(step.formatted()) mm")
                        .font(.caption2).padding(5).allowsHitTesting(false)
                }
            }
        }
        .frame(height: 150)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
        .accessibilityElement(children: .ignore)
        .accessibilityValue("U \(u.formatted()) mm, V \(v.formatted()) mm")
        .accessibilityHint("Edita la posición con los campos Posición U y Posición V.")
        .accessibilityLabel("Boceto en el plano \(plane.title)")
        Toggle("Ajustar a la cuadrícula", isOn: $snap)
        Text(circle ? "Haz clic para colocar el centro." : "Haz clic para colocar la esquina inferior izquierda.")
            .font(.caption).foregroundStyle(.secondary)
    }
}
