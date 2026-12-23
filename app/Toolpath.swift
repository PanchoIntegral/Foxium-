import Foundation
import simd

// Tool tip motion in mm. Z = 0 is the top face of the sheet.
struct ToolMove {
    enum Kind { case travel, plunge, cut, retract }
    let kind: Kind
    let start, end: SIMD3<Double>
    // Counterclockwise turn around a corner of the part.
    var arc: (center: SIMD2<Double>, sweep: Double)?
    var length: Double {
        guard let arc else { return distance(start,end) }
        return arc.sweep*distance(arc.center,[start.x,start.y])
    }
}

// Exterior profile of a closed contour, in one pass. Local simulation only.
struct Toolpath {
    let moves: [ToolMove]
    let feed: Double
    var cutLength: Double { moves.reduce(0) { $0 + ($1.kind == .cut ? $1.length : 0) } }
    // Plunge, cut and retraction at the programmed feed. Travel depends on the machine.
    var feedMinutes: Double { moves.reduce(0) { $0 + ($1.kind == .travel ? 0 : $1.length) }/feed }

    // The last point joins the first only when `closed` is true.
    // shortcut: convex contours only, add offset trimming when a flat outline can be concave.
    init(contour: [SIMD2<Double>], closed: Bool, diameter: Double, depth: Double, feed: Double, retract: Double) throws {
        guard closed else { throw CADFailure.message("El contorno está abierto. Ciérralo para calcular el recorrido exterior.") }
        guard (0.001...10000).contains(diameter) else { throw CADFailure.message("Usa un diámetro de fresa mayor que cero, hasta 10000 mm.") }
        guard (0.001...10000).contains(depth) else { throw CADFailure.message("Usa una profundidad mayor que cero, hasta 10000 mm.") }
        guard (0.001...100000).contains(feed) else { throw CADFailure.message("Usa un avance mayor que cero, hasta 100000 mm/min.") }
        guard (0.001...10000).contains(retract) else {
            throw CADFailure.message("La altura de retirada debe quedar por encima de la cara superior (Z 0), hasta 10000 mm.")
        }
        guard contour.count >= 3, contour.allSatisfy({ abs($0.x) <= 1e6 && abs($0.y) <= 1e6 }),
              zip(contour,contour.dropFirst() + contour.prefix(1)).allSatisfy({ distance($0,$1) >= 0.001 }) else {
            throw CADFailure.message("El contorno necesita al menos tres puntos válidos, distintos y sin repetir el primero al final.")
        }
        // Signed turn at the end of each side.
        func turns(_ points: [SIMD2<Double>]) -> [Double] {
            points.indices.map { i in
                let corner = points[(i+1) % points.count]
                let u = corner - points[i], v = points[(i+2) % points.count] - corner
                return atan2(u.x*v.y - u.y*v.x,dot(u,v))
            }
        }
        let points = turns(contour).reduce(0,+) < 0 ? contour.reversed() : contour
        let corners = turns(points)
        guard corners.allSatisfy({ abs($0) < .pi - 1e-6 }) else {
            throw CADFailure.message("El contorno es degenerado: un lado retrocede sobre el anterior.")
        }
        // Left turns that add up to a single revolution make a simple convex polygon.
        guard corners.allSatisfy({ $0 > -1e-9 }), abs(corners.reduce(0,+) - 2 * .pi) < 1e-6 else {
            throw CADFailure.message("El contorno es cóncavo o se cruza. Esta simulación solo admite contornos convexos.")
        }
        let offsets = points.indices.map { i in
            let side = normalize(points[(i+1) % points.count] - points[i])
            return SIMD2(side.y,-side.x)*(diameter/2)
        }
        func at(_ p: SIMD2<Double>, _ z: Double) -> SIMD3<Double> { [p.x,p.y,z] }
        let entry = points[0] + offsets[0]
        var moves = [ToolMove(kind:.travel,start:at(points[0],retract),end:at(entry,retract)),
                     ToolMove(kind:.plunge,start:at(entry,retract),end:at(entry,-depth))]
        for i in points.indices {
            let next = (i+1) % points.count, corner = points[next]
            let end = at(corner + offsets[i],-depth)
            moves.append(ToolMove(kind:.cut,start:at(points[i] + offsets[i],-depth),end:end))
            moves.append(ToolMove(kind:.cut,start:end,end:at(corner + offsets[next],-depth),arc:(corner,max(corners[i],0))))
        }
        moves.append(ToolMove(kind:.retract,start:at(entry,-depth),end:at(entry,retract)))
        self.moves = moves
        self.feed = feed
    }
}
