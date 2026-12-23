import Foundation
import FoxiumEngine
import simd

enum Fastener: String, Codable, CaseIterable {
    case stud = "Varilla roscada", bolt = "Tornillo hexagonal", nut = "Tuerca", washer = "Arandela"
    var variableLength: Bool { self == .stud || self == .bolt }
}

enum Metric: Int, Codable, CaseIterable {
    case m3 = 3, m4 = 4, m5 = 5, m6 = 6, m8 = 8, m10 = 10

    var dimensions: (pitch: Double, flats: Double, head: Double, nut: Double, washer: Double, thickness: Double, hole: Double) {
        switch self {
        case .m3: (0.5,5.5,2,2.4,7,0.5,3.4)
        case .m4: (0.7,7,2.8,3.2,9,0.8,4.5)
        case .m5: (0.8,8,3.5,4,10,1,5.5)
        case .m6: (1,10,4,5,12,1.6,6.6)
        case .m8: (1.25,13,5.3,6.5,16,1.6,9)
        case .m10: (1.5,17,6.4,8,20,2,11)
        }
    }

    func make(_ part: Fastener, length: Double, error: inout FXError) -> OpaquePointer? {
        let d = dimensions
        let diameter = Double(rawValue)
        if part == .stud { return fx_thread(diameter,d.pitch,length,&error) }
        if part == .washer {
            guard let disk = fx_cylinder(d.washer/2,d.thickness,&error) else { return nil }
            defer { fx_free_shape(disk) }
            return fx_hole(disk,0,0,d.hole,0,&error)
        }
        let hex = PolygonSketch.regular(6,radius: d.flats / sqrt(3))
        guard let stock = fx_extrude_polygon(0,hex.points,6,nil,0,part == .nut ? d.nut : d.head,&error)
        else { return nil }
        defer { fx_free_shape(stock) }
        if part == .nut {
            // Allow 0.1 mm radially and overrun both end faces by a full turn.
            guard let tap = fx_thread(diameter+0.2,d.pitch,d.nut+2*d.pitch,&error) else { return nil }
            defer { fx_free_shape(tap) }
            guard let tool = fx_transform(tap,0,0,-d.pitch,2,0,&error) else { return nil }
            defer { fx_free_shape(tool) }
            return fx_cut(stock,tool,&error)
        }
        guard let shank = fx_thread(diameter,d.pitch,length,&error) else { return nil }
        defer { fx_free_shape(shank) }
        guard let head = fx_transform(stock,0,0,-d.head,2,0,&error) else { return nil }
        defer { fx_free_shape(head) }
        return fx_fuse(shank,head,&error)
    }
}

extension Operation {
    var section: PolygonSketch? {
        switch self {
        case .polygon(let profile) where !profile.isPath && profile.support == nil && profile.openings.isEmpty:
            return profile
        case .sketch(let plane, false, let u, let v, let w, let h):
            return PolygonSketch(plane: plane, vertices: [
                SketchVertex(position: [u,v]), SketchVertex(position: [u+w,v]),
                SketchVertex(position: [u+w,v+h]), SketchVertex(position: [u,v+h])])
        case .sketch(let plane, true, let u, let v, let r, _):
            var circle = PolygonSketch.regular(4,radius: r)
            circle.plane = plane
            for i in circle.vertices.indices {
                circle.vertices[i].position += SIMD2(u,v)
                circle.vertices[i].arcDegrees = 90
            }
            return circle
        default: return nil
        }
    }
}

struct SpurGear: Codable, Equatable {
    var teeth = 24
    var module = 1.5
    var thickness = 8.0
    var bore = 6.0
    var pitchDiameter: Double { module * Double(teeth) }
}

struct Joint: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case hinge = "Giro", slider = "Deslizamiento"
    }
    let kind: Kind
    let referenceCenter: SIMD3<Double>
    var axis = RotationAxis.z
    var pivotOffset = SIMD3<Double>.zero
    var position = 0.0
    var lower = -90.0
    var upper = 90.0
    var unit: String { kind == .hinge ? "°" : "mm" }

    func motion(fixed: SIMD3<Double>, moving: SIMD3<Double>) throws -> Placement {
        guard lower.isFinite, upper.isFinite, lower >= -10000, upper <= 10000, lower < upper,
              position >= lower, position <= upper,
              (0..<3).allSatisfy({ abs(pivotOffset[$0]) <= 10000 && referenceCenter[$0].isFinite })
        else { throw CADFailure.message("Revisa los límites, el pivote y la posición de la articulación.") }
        var direction = SIMD3<Double>.zero
        direction[Int(axis.index)] = 1
        var shift = fixed - referenceCenter
        if kind == .hinge {
            // fx_transform rotates about the moving body's bounding-box center.
            let arm = moving - (referenceCenter + pivotOffset)
            let rotation = simd_quatd(angle: position * .pi / 180, axis: direction)
            shift += rotation.act(arm) - arm
        } else {
            shift += direction * position
        }
        return Placement(x: shift.x, y: shift.y, z: shift.z, axis: axis,
                         degrees: kind == .hinge ? position : 0)
    }
}
