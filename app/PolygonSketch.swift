import Foundation
import FoxiumEngine
import simd

enum SegmentRule: String, Codable, CaseIterable {
    case free = "Libre", horizontal = "Horizontal", vertical = "Vertical", rigid = "Rígido"

    case parallel = "Paralelo", perpendicular = "Perpendicular", tangent = "Tangente"
    case equal = "Igual cuerda"
    var usesReference: Bool { self == .parallel || self == .perpendicular || self == .equal }
    var relative: Bool { usesReference || self == .tangent }

    func links(_ axis: Int) -> Bool {
        self == .rigid || (axis == 0 ? self == .vertical : self == .horizontal)
    }
}

struct SketchVertex: Codable, Equatable {
    var position: SIMD2<Double>
    var arcDegrees: Double?
    var reference: Int?
    var lockedLength: Double?
    var fixed: Bool?
    var rule: SegmentRule = .free  // Applies to the segment starting at this vertex.
}

struct SketchSupport: Codable, Equatable {
    let body: UUID
    let face: UInt32
}

struct PolygonSketch: Codable, Equatable {
    var openPath: Bool?
    var isPath: Bool { openPath == true }
    var support: SketchSupport?
    var opening: SIMD3<Double>?
    private(set) var extraOpenings: [SIMD3<Double>]?
    var openings: [SIMD3<Double>] {
        get { (opening.map { [$0] } ?? []) + (extraOpenings ?? []) }
        set {
            opening = newValue.first
            extraOpenings = newValue.count > 1 ? Array(newValue.dropFirst()) : nil
        }
    }
    var bores: [FXBore] { openings.map { FXBore(u: $0.x,v: $0.y,radius: $0.z) } }
    var plane = Plane.xy
    var planeName: String { support.map { "Cara \($0.face)" } ?? plane.title }

    static func regular(_ sides: Int, radius: Double = 15) -> PolygonSketch {
        PolygonSketch(vertices: (0..<sides).map { i in
            let a = 2 * Double.pi * Double(i) / Double(sides)
            return SketchVertex(position: SIMD2(cos(a),sin(a)) * radius)
        })
    }

    static var slot: PolygonSketch {
        PolygonSketch(vertices: [
            SketchVertex(position: [-10,-5], rule: .horizontal),
            SketchVertex(position: [10,-5], arcDegrees: 180, rule: .vertical),
            SketchVertex(position: [10,5], rule: .horizontal),
            SketchVertex(position: [-10,5], arcDegrees: 180, rule: .vertical)
        ])
    }

    var vertices: [SketchVertex] = []
    var points: [FXPoint] { vertices.map { FXPoint(u: $0.position.x, v: $0.position.y, bulge: tan(($0.arcDegrees ?? 0) * .pi / 720)) } }

    func next(_ i: Int) -> Int { (i + 1) % vertices.count }

    func vector(_ i: Int) -> SIMD2<Double> {
        vertices[next(i)].position - vertices[i].position
    }

    private func constrainedVector(_ i: Int) throws -> SIMD2<Double>? {
        let rule = vertices[i].rule
        let locked = vertices[i].lockedLength
        if let locked {
            guard (0.001...30000).contains(locked), length(vector(i)) >= 0.001, rule != .equal else {
                throw CADFailure.message("Revisa la longitud fija de P\(i+1).")
            }
        }
        guard rule.relative else {
            return locked.map { normalize(vector(i)) * $0 }
        }
        let previous = (i + vertices.count - 1) % vertices.count
        let ref = rule == .tangent ? previous : (vertices[i].reference ?? previous)
        guard vertices.indices.contains(ref), ref != i, !isPath || ref < vertices.count-1, length(vector(ref)) >= 0.001,
              length(vector(i)) >= 0.001 else { throw CADFailure.message("Selecciona un segmento de referencia válido.") }
        if rule == .equal { return normalize(vector(i)) * length(vector(ref)) }
        let direction = normalize(vector(ref))
        let angle: Double
        if rule == .tangent {
            // End tangent of the incoming arc equals the start tangent of the outgoing arc.
            angle = ((vertices[previous].arcDegrees ?? 0) + (vertices[i].arcDegrees ?? 0)) * .pi/360
        } else {
            angle = rule == .parallel ? 0 : .pi/2
        }
        let rotated = direction * cos(angle) + SIMD2(-direction.y,direction.x) * sin(angle)
        let sign: Double = rule != .tangent && dot(rotated,vector(i)) < 0 ? -1 : 1
        return rotated * (sign * (locked ?? length(vector(i))))
    }

    // Iterate on a copy. A conflicting cycle must not leave a half-adjusted profile.
    mutating func solveRelations() throws {
        let linked = vertices.indices.filter { vertices[$0].rule.relative || vertices[$0].lockedLength != nil }
        guard !linked.isEmpty else { return }
        var candidate = self
        for _ in 0..<64 {
            var changed = false
            for i in linked {
                guard let target = try candidate.constrainedVector(i),
                      length(target-candidate.vector(i)) > 1e-8 else { continue }
                let j = next(i)
                do {
                    try candidate.move(j,to: candidate.vertices[i].position+target,keeping: i)
                } catch {
                    // A fixed endpoint may require solving the segment from the opposite end.
                    try candidate.move(i,to: candidate.vertices[j].position-target,keeping: j)
                }
                changed = true
            }
            if !changed { self = candidate; return }
        }
        throw CADFailure.message("No se pudieron cumplir todas las relaciones a la vez. Libera un segmento.")
    }

    mutating func trimCorner(_ i: Int, distance: Double) throws {
        let prev = (i + vertices.count - 1) % vertices.count
        guard !isPath || (i > 0 && i+1 < vertices.count), vertices.count < 128, distance >= 0.001, distance+0.001 < min(length(vector(prev)),length(vector(i))),
              vertices[prev].arcDegrees == nil, vertices[i].arcDegrees == nil,
              vertices[prev].rule != .rigid, vertices[i].rule != .rigid, vertices[i].fixed != true,
              vertices[prev].lockedLength == nil, vertices[i].lockedLength == nil else {
            throw CADFailure.message("Libera el punto y las dos rectas. Usa una distancia menor que ambos lados.")
        }
        let point = vertices[i].position
        let a = point - normalize(vector(prev)) * distance
        let b = point + normalize(vector(i)) * distance
        for j in vertices.indices {
            if let ref = vertices[j].reference, ref >= i { vertices[j].reference = ref + 1 }
        }
        vertices[i].position = b
        vertices.insert(SketchVertex(position: a),at: i)
    }

    mutating func extendCorner(_ i: Int) throws {
        let prev = (i + vertices.count - 1) % vertices.count
        let j = next(i)
        guard !isPath || (i > 0 && i+2 < vertices.count), vertices.count > 3, [prev,i,j].allSatisfy({ vertices[$0].arcDegrees == nil && vertices[$0].rule != .rigid && vertices[$0].lockedLength == nil && vertices[$0].fixed != true }),
              !vertices.contains(where: { $0.reference == i }) else {
            throw CADFailure.message("Elige una recta sin referencias entre otras dos rectas libres.")
        }
        let a = vector(prev), b = vector(j)
        func cross2(_ u: SIMD2<Double>, _ v: SIMD2<Double>) -> Double { u.x*v.y-u.y*v.x }
        let det = cross2(a,b)
        let delta = vector(i)
        let t = cross2(delta,b)/det, u = cross2(a,delta)/det
        let point = vertices[i].position + a*t
        guard abs(det) > 1e-10, t >= 0, u >= 0, abs(point.x)<=10000, abs(point.y)<=10000 else {
            throw CADFailure.message("Los lados vecinos no se encuentran al prolongarlos.")
        }
        vertices[j].position = point
        vertices.remove(at: i)
        repairReferences(afterRemoving: i)
    }

    mutating func repairReferences(afterRemoving i: Int) {
        for j in vertices.indices {
            guard let ref = vertices[j].reference else { continue }
            if ref == i {
                vertices[j].rule = .free
                vertices[j].reference = nil
            } else if ref > i { vertices[j].reference = ref - 1 }
        }
    }

    func validate() throws {
        if openings.count > 32 || openings.contains(where: { !(0.001...10000).contains($0.z) }) {
            throw CADFailure.message("Radio del hueco fuera de rango.")
        }
        if isPath {
            guard (2...128).contains(vertices.count), openings.isEmpty, support == nil,
                  vertices.last?.rule == .free, vertices.last?.arcDegrees == nil, vertices.last?.lockedLength == nil else {
                throw CADFailure.message("La trayectoria requiere de 2 a 128 puntos en un plano principal sin huecos.")
            }
        } else if !(3...128).contains(vertices.count) {
            throw CADFailure.message("El perfil necesita entre 3 y 128 vértices.")
        }
        for i in vertices.indices {
            if let angle = vertices[i].arcDegrees, !(-180...180).contains(angle) {
                throw CADFailure.message("El arco admite de −180° a 180°.")
            }
            let rule = vertices[i].rule
            let d = vector(i)
            if let target = try constrainedVector(i), length(target-d) > 1e-7 {
                throw CADFailure.message("La relación del segmento \(i+1) no se cumple.")
            }
            if (rule == .horizontal && abs(d.y) > 1e-8) || (rule == .vertical && abs(d.x) > 1e-8) {
                throw CADFailure.message("La geometría no cumple la restricción del segmento \(i + 1).")
            }
        }
    }

    // Move each connected group by the same amount along its constrained axis.
    mutating func move(_ i: Int, to point: SIMD2<Double>, keeping anchor: Int? = nil) throws {
        var result = vertices
        for axis in 0...1 {
            let delta = point[axis] - vertices[i].position[axis]
            guard delta != 0 else { continue }
            var visited: Set<Int> = []
            var stack = [i]
            while let j = stack.popLast() {
                guard visited.insert(j).inserted else { continue }
                guard vertices[j].fixed != true else {
                    throw CADFailure.message("P\(j+1) está fijo. Libéralo para moverlo.")
                }
                guard j != anchor else { throw CADFailure.message("Otra restricción impide cambiar esta cota.") }
                result[j].position[axis] += delta
                let previous = (j + vertices.count - 1) % vertices.count
                if vertices[j].rule.links(axis) { stack.append(next(j)) }
                if previous != anchor && vertices[previous].rule.links(axis) { stack.append(previous) }
            }
        }
        guard result.allSatisfy({ abs($0.position.x) <= 10000 && abs($0.position.y) <= 10000 }) else {
            throw CADFailure.message("Coordenadas fuera de rango.")
        }
        vertices = result
    }

    mutating func orient(_ i: Int, degrees: Double) throws {
        guard degrees.isFinite else { throw CADFailure.message("Ángulo no válido.") }
        let angle = degrees.truncatingRemainder(dividingBy: 360) * .pi / 180
        let target = vertices[i].position + SIMD2(cos(angle),sin(angle)) * length(vector(i))
        try move(next(i), to: target, keeping: i)
        vertices[i].reference = nil
        vertices[i].rule = .rigid
    }

    mutating func setSegment(_ i: Int, rule: SegmentRule, length mm: Double) throws {
        guard mm.isFinite, (0.001...30000).contains(mm) else { throw CADFailure.message("Longitud no válida.") }
        let d = vector(i)
        guard length(d) > 0 else { throw CADFailure.message("Separa los vértices coincidentes.") }

        let direction: SIMD2<Double>
        switch rule {
        case .horizontal: direction = SIMD2(d.x < 0 ? -1 : 1, 0)
        case .vertical: direction = SIMD2(0, d.y < 0 ? -1 : 1)
        case .free, .rigid, .equal, .parallel, .perpendicular, .tangent: direction = normalize(d)
        }
        if length(direction*mm-d) > 1e-10 {
            try move(next(i), to: vertices[i].position + direction * mm, keeping: i)
        }
        if rule.usesReference {
            if vertices[i].reference == nil {
                let count = vertices.count - (isPath ? 1 : 0)
                guard count > 1 else { throw CADFailure.message("Añade otro segmento como referencia.") }
                vertices[i].reference = (i + count - (rule == .parallel && count > 3 ? 2 : 1)) % count
            }
        } else { vertices[i].reference = nil }
        if vertices[i].lockedLength != nil {
            guard rule != .equal else { throw CADFailure.message("Libera la longitud antes de igualar cuerdas.") }
            vertices[i].lockedLength = mm
        }
        vertices[i].rule = rule
    }
}
