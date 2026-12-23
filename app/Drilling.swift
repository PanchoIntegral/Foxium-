import Foundation

struct Drilling: Codable, Equatable {
    enum Layout: String, CaseIterable, Codable {
        case grid = "Rectangular", ring = "Circular"
    }
    var layout = Layout.grid
    var plane = Plane.xy
    var u = 0.0, v = 0.0, diameter = 3.4
    var countersink: Double?
    var columns = 2, rows = 2
    var pitchU = 10.0, pitchV = 10.0, radius = 10.0, angle = 0.0

    func centers() throws -> [SIMD2<Double>] {
        guard (1...64).contains(columns), (1...64).contains(rows),
              diameter.isFinite, diameter > 0, angle.isFinite else {
            throw CADFailure.message("Revisa las cantidades y el diámetro.")
        }
        let spacing = countersink ?? diameter
        guard spacing >= diameter, spacing.isFinite else { throw CADFailure.message("Revisa el avellanado.") }
        let center = SIMD2(u,v)
        switch layout {
        case .grid:
            guard columns * rows <= 64, columns == 1 || pitchU > spacing, rows == 1 || pitchV > spacing
            else { throw CADFailure.message("Usa hasta 64 agujeros y pasos mayores que el diámetro.") }
            return (0..<(columns * rows)).map { i in
                let x = Double(i % columns) - Double(columns-1)/2
                let y = Double(i / columns) - Double(rows-1)/2
                return center + SIMD2(x*pitchU,y*pitchV)
            }
        case .ring:
            guard columns >= 2, 2*radius*sin(.pi/Double(columns)) > spacing
            else { throw CADFailure.message("Usa al menos dos agujeros y aumenta el radio para evitar solapes.") }
            return (0..<columns).map { i in
                let a = angle * .pi / 180 + 2 * .pi * Double(i)/Double(columns)
                return center + SIMD2(cos(a),sin(a)) * radius
            }
        }
    }
}
