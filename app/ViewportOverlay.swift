import AppKit
import simd

final class ViewportOverlay: NSView {
    var right = SIMD3<Float>(1, 0, 0)
    var up = SIMD3<Float>(0, 1, 0)
    var center = SIMD3<Float>.zero
    var scale = SIMD2<Float>(repeating: 1)
    var pan = SIMD2<Float>.zero
    var showDimensions = false
    var body: Body?
    private var faces: [(NSBezierPath, String)] = []
    private let colors: [NSColor] = [.systemRed, .systemGreen, .systemBlue]
    private let names = [["Izquierda", "Lateral"], ["Frontal", "Posterior"], ["Inferior", "Superior"]]

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    func preset(at point: CGPoint) -> String? {
        faces.first { $0.0.contains(point) }?.1
    }

    private func project(_ v: SIMD3<Float>) -> SIMD2<Float> { SIMD2(dot(v, right), dot(v, up)) }

    var showAxes = false
    var translation = SIMD3<Float>.zero

    struct Handle {
        let index: Int
        let start: SIMD2<Float>
        let unit: SIMD2<Float> // projected points per millimetre
        var direction: SIMD2<Float> { normalize(unit) }
        var tip: SIMD2<Float> { start + direction*69 }
    }

    var handles: [Handle] {
        guard showAxes, let body else { return [] }
        let half = SIMD2(Float(bounds.width), Float(bounds.height))/2
        let pivot = (body.minimum+body.maximum)/2 + translation
        let start = (project(pivot-center)*scale + pan + 1)*half
        return (0..<3).compactMap { i in
            let axis = SIMD2(right[i],up[i])
            let unit = axis*scale*half
            guard length(axis) > 0.12, length(unit) > 0 else { return nil }
            return Handle(index:i,start:start,unit:unit)
        }
    }

    func handle(at point: CGPoint) -> Handle? {
        guard preset(at: point) == nil else { return nil }
        let cursor = SIMD2(Float(point.x),Float(point.y))
        var best: Handle?
        var distance: Float = 9
        for handle in handles {
            let along = dot(cursor-handle.start,handle.direction)
            let nearest = handle.start + handle.direction * min(84,max(18,along))
            let delta = length(cursor-nearest)
            if delta < distance { best = handle; distance = delta }
        }
        return best
    }

    private func drawHandles() {
        for handle in handles {
            let i = handle.index, d = handle.direction, end = handle.tip
            let normal = SIMD2(-d.y,d.x)
            let path = NSBezierPath()
            path.move(to: (handle.start + d*8).point)
            path.line(to: end.point)
            path.move(to: (end-d*11+normal*5).point)
            path.line(to: end.point)
            path.line(to: (end-d*11-normal*5).point)
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            NSColor.black.withAlphaComponent(0.65).setStroke()
            path.lineWidth = 5
            path.stroke()
            colors[i].setStroke()
            path.lineWidth = 3
            path.stroke()
            label(["X","Y","Z"][i],at:end+d*15,color:colors[i])
            if translation[i] != 0 {
                let value = translation[i].formatted(.number.precision(.fractionLength(0...2)))
                label(value+" mm",at:handle.start + SIMD2(0,-24))
            }
        }
    }

    private func label(_ text: String, at p: SIMD2<Float>, color: NSColor = .white) {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                                                   .foregroundColor: color]
        let size = text.size(withAttributes: attrs)
        let origin = CGPoint(x: CGFloat(p.x) - size.width/2, y: CGFloat(p.y) - size.height/2)
        NSColor(white: 0.09, alpha: 0.9).setFill()
        NSBezierPath(roundedRect: CGRect(origin: origin, size: size).insetBy(dx: -4, dy: -2),
                     xRadius: 4, yRadius: 4).fill()
        text.draw(at: origin, withAttributes: attrs)
    }

    override func draw(_ dirtyRect: NSRect) {
        faces.removeAll(keepingCapacity: true)
        let size = SIMD2(Float(bounds.width), Float(bounds.height))
        if showDimensions, let body { drawDimensions(body, size: size) }
        if showAxes { drawHandles() }
        let eye = cross(right, up)
        let origin = size - SIMD2<Float>(61, 61)
        for axis in 0..<3 {
            let sign: Float = eye[axis] >= 0 ? 1 : -1
            guard abs(eye[axis]) > 0.001 else { continue }
            var v = SIMD3<Float>.zero
            v[axis] = sign
            let faceCenter = origin + project(v) * 26
            let path = NSBezierPath()
            for (a,b) in [(-1,-1),(1,-1),(1,1),(-1,1)] {
                v[(axis+1)%3] = Float(a)
                v[(axis+2)%3] = Float(b)
                let point = (origin + project(v) * 26).point
                if path.isEmpty { path.move(to: point) } else { path.line(to: point) }
            }
            path.close()
            NSColor(white: 0.16 + CGFloat(abs(eye[axis])) * 0.16, alpha: 0.97).setFill()
            path.fill()
            NSColor(white: 0.78, alpha: 0.8).setStroke()
            path.stroke()
            faces.append((path, names[axis][sign > 0 ? 1 : 0]))
            if abs(eye[axis]) > 0.38 {
                label((sign > 0 ? "+" : "−") + ["X","Y","Z"][axis], at: faceCenter, color: colors[axis])
            }
        }
    }

    private func drawDimensions(_ body: Body, size: SIMD2<Float>) {
        func screen(_ p: SIMD3<Float>) -> SIMD2<Float> {
            (project(p + translation - center) * scale + pan + 1) * size / 2
        }
        let midpoint = screen((body.minimum + body.maximum) / 2)
        for axis in 0..<3 {
            var delta = SIMD3<Float>.zero
            delta[axis] = body.maximum[axis] - body.minimum[axis]
            let vector = screen(body.minimum + delta) - screen(body.minimum)
            guard length(vector) > 48 else { continue }
            var normal = normalize(SIMD2(-vector.y, vector.x))
            if axis == 1 { normal = -normal }
            var corner = body.minimum
            for other in 0..<3 where other != axis {
                var offset = SIMD3<Float>.zero
                offset[other] = 1
                if dot(project(offset), normal) > 0 { corner[other] = body.maximum[other] }
            }
            var p = screen(corner)
            if (p + vector/2 + normal * 24).outside(size) {
                p = midpoint * 2 - p - vector
                normal = -normal
            }
            let path = NSBezierPath()
            for end in [p, p + vector] {
                path.move(to: (end + normal * 4).point)
                path.line(to: (end + normal * 29).point)
            }
            path.move(to: (p + normal * 24).point)
            path.line(to: (p + vector + normal * 24).point)
            NSColor.white.withAlphaComponent(0.75).setStroke()
            path.stroke()
            let value = body.dimensions[axis].formatted(.number.precision(.fractionLength(0...3)))
            label("\(["X", "Y", "Z"][axis])  \(value) mm", at: p + vector/2 + normal * 24)
        }
    }
}

private extension SIMD2 where Scalar == Float {
    var point: CGPoint { CGPoint(x: CGFloat(x), y: CGFloat(y)) }
    func outside(_ bounds: Self) -> Bool { x < 44 || y < 14 || x > bounds.x - 44 || y > bounds.y - 14 }
}
