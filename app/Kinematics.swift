import Foundation
import simd

struct Bearing: Codable, Equatable {
    var bore = 8.0
    var outer = 22.0
    var width = 7.0
    var ball = 4.0
    var count = 7

    // Ideal rolling, fixed outer race and zero contact angle.
    var orbitalRatio: Double { 0.5 * (1 - 2*ball/(outer+bore)) }
}

struct GearPose {
    let gear: SpurGear
    var center = SIMD3<Double>.zero
    var phase = 0.0
    var ratio = 1.0
    var driver: UUID?

    func driven(by first: GearPose, id: UUID, angle: Double) throws -> GearPose {
        guard driver == nil, abs(gear.module-first.gear.module) < 1e-8,
              angle.isFinite, abs(angle) <= 360 else {
            throw CADFailure.message("La segunda rueda debe estar libre. Usa el mismo módulo y un ángulo entre −360° y 360°.")
        }
        let phi = angle * .pi/180
        let distance = (gear.pitchDiameter + first.gear.pitchDiameter)/2
        let factor = Double(first.gear.teeth)/Double(gear.teeth)
        // A tooth facing the line of centers on one wheel meets a gap on the other.
        let orientation = phi + .pi - .pi/Double(gear.teeth) + (phi-first.phase)*factor
        let location = first.center + SIMD3(cos(phi),sin(phi),0)*distance
        return GearPose(gear: gear, center: location, phase: orientation.remainder(dividingBy: 2 * .pi),
                        ratio: -first.ratio*factor, driver: id)
    }

    func transformed(_ motion: Placement, about pivot: SIMD3<Double>) -> GearPose {
        let radians = motion.degrees.remainder(dividingBy: 360) * .pi/180
        let rotation = simd_quatd(angle: radians,axis: [0,0,1])
        let origin = pivot + rotation.act(center-pivot) + SIMD3(motion.x,motion.y,motion.z)
        return GearPose(gear: gear,center: origin,phase: phase + radians)
    }

    func placement(to target: GearPose, about pivot: SIMD3<Double>) -> Placement {
        var move = Placement(degrees: (target.phase-phase)*180 / .pi)
        let delta = target.center - transformed(move,about: pivot).center
        move.x = delta.x
        move.y = delta.y
        move.z = delta.z
        return move
    }
}

enum KinematicMotion {
    case gear(GearPose)
    case bearing(Bearing, SIMD3<Double>)
    case joint(Joint, SIMD3<Double>)

    var wheel: GearPose? {
        if case .gear(let pose) = self { return pose }
        return nil
    }

    func matrix(turns: Double, innerRace: Bool = false) -> simd_float4x4 {
        var axis = SIMD3<Float>(0,0,1)
        let pivot: SIMD3<Double>
        let radians: Double
        switch self {
        case .gear(let pose):
            pivot = pose.center
            radians = (turns*pose.ratio).remainder(dividingBy: 1)*2 * .pi
        case .bearing(let bearing,let center):
            pivot = center
            radians = (turns*(innerRace ? 1 : bearing.orbitalRatio)).remainder(dividingBy: 1)*2 * .pi
        case .joint(let joint,let origin):
            let range = joint.upper-joint.lower
            let start = (joint.position-joint.lower)/range
            let fraction = abs((start+turns*2).remainder(dividingBy: 2))
            let delta = range*(fraction-start)
            axis = .zero
            axis[Int(joint.axis.index)] = 1
            if joint.kind == .slider {
                var matrix = matrix_identity_float4x4
                matrix.columns.3 = SIMD4(axis*Float(delta),1)
                return matrix
            }
            pivot = origin
            radians = delta * .pi/180
        }
        let q = simd_quatf(angle: Float(radians),axis: axis)
        var matrix = simd_float4x4(q)
        let p = SIMD3<Float>(pivot)
        matrix.columns.3 = SIMD4(p-q.act(p),1)
        return matrix
    }
}

struct Playback {
    var rpm = 12.0
    private(set) var turns = 0.0
    private(set) var started: TimeInterval?
    var playing: Bool { started != nil }

    func position(at time: TimeInterval) -> Double {
        turns + (time-(started ?? time))*rpm/60
    }

    mutating func update(at time: TimeInterval, running: Bool, speed: Double? = nil) {
        turns = position(at: time)
        started = running ? time : nil
        if let speed { rpm = speed }
    }
}
