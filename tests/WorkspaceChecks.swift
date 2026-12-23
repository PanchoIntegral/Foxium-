import PDFKit
import AppKit
import Foundation
import FoxiumEngine
import Metal
import simd
import SwiftUI

@main
struct WorkspaceChecks {
    @MainActor
    static func checkEngineering() throws {
        var path = PolygonSketch(openPath:true,vertices:[
            SketchVertex(position:[0,0]), SketchVertex(position:[5,0]), SketchVertex(position:[5,2])
        ])
        try path.setSegment(1,rule:.equal,length:2)
        try path.solveRelations()
        try path.validate()
        precondition(path.vertices[2].position == [5,5])
        try path.move(0,to:[-2,0])
        try path.solveRelations()
        precondition(length(path.vector(1)) == 7)
        var chain = PolygonSketch(openPath:true,vertices:[
            SketchVertex(position:[0,0],lockedLength:5,fixed:true),
            SketchVertex(position:[3,3],lockedLength:5),
            SketchVertex(position:[6,0],fixed:true)
        ])
        try chain.solveRelations()
        try chain.validate()
        precondition(length(chain.vertices[1].position - [3,4]) < 1e-6)
        let saved = try JSONDecoder().decode(PolygonSketch.self,from:JSONEncoder().encode(chain))
        precondition(saved == chain)
        chain.vertices[1].lockedLength = 20
        let before = chain
        do {
            try chain.solveRelations()
            fatalError("Incompatible lengths accepted")
        } catch { precondition(chain == before) }
        var elbow = PolygonSketch(openPath:true,vertices:[
            SketchVertex(position:[0,0],fixed:true,rule:.horizontal),
            SketchVertex(position:[5,0],reference:0,lockedLength:7,rule:.perpendicular),
            SketchVertex(position:[8,3])
        ])
        try elbow.solveRelations()
        try elbow.validate()
        precondition(length(elbow.vector(1) - [0,7]) < 1e-7)
        do {
            try elbow.move(0,to:[1,0])
            fatalError("Fixed point moved")
        } catch { precondition(elbow.vertices[0].position == .zero) }
        print("Fixed points, simultaneous lengths, constraints and rollback passed.")
        let bend = SheetBend()
        let f = Feature(operation:.bend(bend))
        let project = Project(features:[f])
        let restored = try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(project))
        let folded = try Kernel.bodies(restored)[0]
        precondition(length(folded.dimensions - [45,25,30]) < 1e-5)
        precondition(abs(folded.volume - (120 + 4 * Double.pi)*30) < 1e-4)
        precondition(abs(bend.flatLength - (60 + 1.9 * Double.pi)) < 1e-8)
        for angle in [45.0,135.0] {
            let bent = SheetBend(angle:angle)
            let piece = Feature(operation:.bend(bent))
            let solid = try Kernel.bodies(Project(features:[piece]))[0]
            let radians = angle * Double.pi/180
            precondition(abs(solid.volume - (120 + 8*radians)*30) < 1e-4)
            precondition(abs(bent.flatLength - (60 + 3.8*radians)) < 1e-8)
            let outline = try bent.flatDXF()
            precondition(String(decoding:outline,as:UTF8.self).contains(String(bent.flatLength)))
        }
        do {
            _ = try SheetBend(angle:180).flatDXF()
            fatalError("Invalid bend angle accepted")
        } catch {}
        let flat = String(decoding:try bend.flatDXF(),as:UTF8.self)
        precondition(flat.contains(String(bend.flatLength)) && flat.components(separatedBy:"CORTE").count == 5)
        do {
            _ = try SheetBend(k:1.1).flatDXF()
            fatalError("Invalid K accepted")
        } catch {}
        let bar = Feature(operation:.box(10,10,100))
        let copy = Feature(operation:.transform(bar.id,Placement(x:20,copy:true)))
        let assembly = Project(features:[bar,copy])
        let report = PartsReport(project:assembly,parts:try Kernel.bodies(assembly))
        precondition(length(report.centroid - [15,5,50]) < 1e-6)
        precondition(abs(report.volume-20000) < 1e-5)
        let csv = String(decoding:report.csv(density:7.85),as:UTF8.self)
        precondition(csv.contains(bar.id.uuidString) && csv.contains(copy.id.uuidString))
        let load = report.tension(bar.id,force:1000,modulusGPa:200)!
        precondition(load.stress == 10 && abs(load.extensionMM-0.005) < 1e-10)
        precondition(report.tension(copy.id,force:100,modulusGPa:1) == nil)
        precondition(report.tension(bar.id,force:100,modulusGPa:0) == nil)
        print("Sketch equality, bend, flat DXF, BOM, centroid and tension passed.")
    }

    @MainActor
    static func checkTransmission() async throws {
        let bearing = Feature(operation: .bearing(Bearing()))
        let bearingProject = Project(features: [bearing])
        let ring = try Kernel.bodies(bearingProject)[0]
        precondition(length(ring.dimensions - [22,22,7]) < 0.001)
        precondition(ring.isClosedMesh(),"bearing mesh")
        let ends = ring.raceEnds!
        precondition(ends.inner > 0 && ends.outer > ends.inner && ends.outer < ring.vertices.count)
        precondition(ends.outerLine <= ring.outlines.count && ends.innerLine < ends.outerLine)
        let inner = ring.motion!.matrix(turns:0.25,innerRace:true)
        precondition(length(inner.columns.0 - SIMD4<Float>(0,1,0,0)) < 0.001)
        for stl in [false,true] {
            let bytes = try Kernel.export(bearingProject,body: bearing.id,stl: stl,deflection: 0.05)
            precondition(bytes.count > 1000)
        }
        let a = Feature(operation: .gear(SpurGear(teeth: 20,module: 1)))
        let b = Feature(operation: .gear(SpurGear(teeth: 40,module: 1)))
        let c = Feature(operation: .gear(SpurGear(teeth: 25,module: 1)))
        let drive = Feature(operation: .transmission(a.id,b.id,0))
        let output = Feature(operation: .transmission(drive.id,c.id,90))
        let project = Project(features: [a,b,c,drive,output])
        let data = try JSONEncoder().encode(project)
        let restored = try JSONDecoder().decode(Project.self,from:data)
        let bodies = try Kernel.bodies(restored)
        let first = bodies[1].motion!.wheel!, last = bodies[2].motion!.wheel!
        precondition(bodies.count == 3 && first.ratio == -0.5 && last.ratio == 0.8)
        precondition(first.center == [30,0,0] && length(last.center-[30,32.5,0])<1e-7)
        let moved = bodies[1].motion!.matrix(turns:0.5) * SIMD4<Float>(31,0,0,1)
        precondition(length(moved-[30,-1,0,1])<0.0001)
        let shift = bodies[2].motion!.matrix(turns:10)
        precondition(length(shift.columns.3-SIMD4<Float>(0,0,0,1)) < 0.0001)
        var invalid = project
        invalid.features[1].operation = .gear(SpurGear(teeth: 40,module: 2))
        do {
            _ = try Kernel.bodies(invalid)
            fatalError("Different gear modules accepted")
        } catch {}
        var clock = Playback()
        clock.update(at: 0,running:true,speed:60)
        clock.update(at: 2,running:false)
        precondition(clock.position(at:100)==2)
        clock.update(at: 100,running:true,speed:-30)
        precondition(clock.position(at:101)==1.5)
        clock.update(at: 101,running:true,speed:120)
        precondition(clock.position(at:102)==3.5)
        let joint = Joint(kind:.slider,referenceCenter:.zero,axis:.x,position:2,lower:0,upper:8)
        let linear = KinematicMotion.joint(joint,.zero)
        precondition(linear.matrix(turns:0.375).columns.3.x == 6)
        precondition(linear.matrix(turns:0.875).columns.3.x == -2)
        let workspace = Workspace()
        workspace.open(from: URL(fileURLWithPath:"examples/Transmision.foxium"),asCopy:true)
        while workspace.busy { try await Task.sleep(for:.milliseconds(10)) }
        precondition(workspace.location == nil && workspace.bodies.count == 4 && workspace.issue == nil)
        let rates = workspace.bodies.compactMap { $0.motion?.wheel?.ratio }
        precondition(rates == [1,-0.5,20.0/24.0])
        workspace.new()
        for feature in [a,b,drive] {
            workspace.apply(feature)
            while workspace.busy { try await Task.sleep(for:.milliseconds(10)) }
            precondition(workspace.issue == nil)
        }
        let rev = workspace.revision
        let view = MetalViewport()
        view.frame = CGRect(x:0,y:0,width:640,height:480)
        view.load(workspace.bodies)
        view.playback = clock
        view.draw(in:view)
        precondition(workspace.revision == rev)
        workspace.moveHistory(back:true)
        while workspace.busy { try await Task.sleep(for:.milliseconds(10)) }
        precondition(workspace.bodies.last?.id == b.id)
        workspace.moveHistory(back:false)
        while workspace.busy { try await Task.sleep(for:.milliseconds(10)) }
        precondition(workspace.bodies.last?.motion?.wheel?.ratio == -0.5)
        print("Bearing mesh and export, transmission, timing, motion limits and history passed.")
    }

    @MainActor
    static func checkMechanisms() async throws {
        let gear = Feature(operation: .gear(SpurGear()))
        let project = Project(features: [gear])
        let wheel = try Kernel.bodies(project)[0]
        precondition(wheel.isClosedMesh() && abs(wheel.dimensions.z-8)<1e-5)
        let solid = Feature(operation: .gear(SpurGear(bore: 0)))
        let full = try Kernel.bodies(Project(features: [solid]))[0]
        precondition(abs(full.volume-wheel.volume-72*Double.pi) < 0.01)
        let data = try Kernel.export(project,body: gear.id,stl: false,deflection: 0.05)
        let imported = Feature(operation: .imported(try Kernel.importSTEP(data)))
        let copy = try Kernel.bodies(Project(features: [imported]))[0]
        precondition(abs(copy.volume-wheel.volume)<0.1)
        let anchor = Feature(operation: .box(10,10,10))
        let arm = Feature(operation: .box(20,4,2),finish: .copper)
        var joint = Joint(kind: .hinge,referenceCenter: [5,5,5],pivotOffset: [-5,-5,0],position: 90)
        let hinge = Feature(operation: .joint(anchor.id,arm.id,joint))
        let assembly = Project(features: [anchor,arm,hinge])
        let restored = try JSONDecoder().decode(Project.self,from: JSONEncoder().encode(assembly))
        let output = try Kernel.bodies(restored)
        precondition(output.count == 2 && output[1].finish == .copper)
        precondition(length(output[1].minimum - [-4,0,0]) < 0.0001)
        precondition(length(output[1].maximum - [0,20,2]) < 0.0001)
        joint.position = 91
        do {
            _ = try joint.motion(fixed: .zero,moving: .zero)
            fatalError("Joint limit ignored")
        } catch {}
        let slider = Joint(kind: .slider,referenceCenter: [5,5,5],axis: .y,position: -8)
        var slide = Feature(operation: .joint(anchor.id,arm.id,slider))
        slide.finish = .blue
        var track = Project(features: [anchor,arm,slide])
        track.features[0].operation = .box(20,10,10)
        let shifted = try Kernel.bodies(track)[1]
        precondition(length(shifted.minimum - [5,-8,0])<0.0001 && shifted.finish == .blue)
        let store = Workspace()
        func wait() async throws {
            while store.busy { try await Task.sleep(for: .milliseconds(10)) }
            precondition(store.issue == nil)
        }
        for item in assembly.features {
            store.apply(item)
            try await wait()
        }
        let changed = Feature(id: hinge.id, operation: .joint(anchor.id,arm.id,Joint(kind: .hinge,referenceCenter: [5,5,5])))
        store.previewFeature(changed)
        try await wait()
        precondition(length(store.featurePreview!.last!.minimum) < 0.0001 && store.bodies.last?.minimum == output.last?.minimum)
        store.apply(changed)
        try await wait()
        precondition(store.featurePreview == nil && length(store.bodies.last!.minimum) < 0.0001)
        store.moveHistory(back:true)
        try await wait()
        precondition(store.bodies.last?.minimum == output.last?.minimum)
        store.moveHistory(back:false)
        try await wait()
        precondition(length(store.bodies.last!.minimum) < 0.0001)
        print("Gear opening, STEP round trip, hinge, slider, limits and persistence passed.")
    }

    @MainActor
    static func checkExplosion() async throws {
        precondition(explosionDirections([]).isEmpty)
        let base = Feature(operation: .box(30,20,10))
        let core = Feature(operation: .box(10,10,30)), centered = Feature(operation: .transform(core.id,Placement(x:10,y:5,z:-10)))
        let side = Feature(operation: .box(10,10,10)), aside = Feature(operation: .transform(side.id,Placement(x:40)))
        let store = Workspace()
        for item in [base,core,centered,side,aside] {
            store.apply(item)
            while store.busy { try await Task.sleep(for: .milliseconds(10)) }
            precondition(store.issue == nil)
        }
        let bodies = store.bodies
        precondition(bodies.count == 3)
        let single = explosionDirections([bodies[0]])
        precondition(single == [bodies[0].id: .zero])
        let directions = explosionDirections(bodies)
        precondition(directions == explosionDirections(bodies.reversed()))
        precondition(Set(directions.values.map { normalize($0) }).count == 3)
        // Several coincident bodies still get one direction each.
        let stack = try Kernel.bodies(Project(features: (0..<9).map { _ in Feature(operation: .box(10,10,10)) }))
        let fan = explosionDirections(stack).values.map { normalize($0) }
        for i in fan.indices { for j in 0..<i { precondition(distance(fan[i],fan[j]) > 0.1) } }

        func state() throws -> [Data] {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            return try [encoder.encode(store.project)] + bodies.map {
                try Kernel.export(store.project,body: $0.id,stl: true,deflection: 0.05)
            }
        }
        store.select([bodies[1].id])
        let before = try state(), overlap = try Kernel.overlap(store.project,bodies[0].id,bodies[1].id)
        let revision = store.revision, selection = store.selectionIDs, dirty = store.dirty
        precondition(abs(overlap-1000) < 0.001)

        let view = MetalViewport()
        view.frame = CGRect(x: 0,y: 0,width: 640,height: 480)
        let window = NSWindow(contentRect: view.bounds,styleMask: .borderless,backing: .buffered,defer: false)
        window.contentView = view
        view.load(bodies)
        view.selected = Set(selection)
        view.orient("Frontal")
        let center = view.overlay.center, scale = view.overlay.scale
        var picked: (UUID?,UInt32?,UInt32?)?
        view.pick = { id,face,edge,_ in picked = (id,face,edge) }
        func click(_ p: SIMD3<Float>, _ flags: NSEvent.ModifierFlags = []) {
            let o = view.overlay, q = p-o.center
            let ndc = SIMD2(dot(q,o.right),dot(q,o.up))*o.scale + 1
            let point = view.convert(CGPoint(x: CGFloat(ndc.x)*320,y: CGFloat(ndc.y)*240),to: nil)
            picked = nil
            for kind in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                let event = NSEvent.mouseEvent(with: kind,location: point,modifierFlags: flags,timestamp: 0,
                    windowNumber: window.windowNumber,context: nil,eventNumber: 1,clickCount: 1,pressure: 1)!
                kind == .leftMouseDown ? view.mouseDown(with: event) : view.mouseUp(with: event)
            }
        }
        view.offsets = directions.mapValues { $0*1.5 }
        view.redraw()
        precondition(view.overlay.scale.x < scale.x,"The frame must grow with the assembly")
        for body in bodies {
            let shift = directions[body.id]!*1.5
            click((body.minimum+body.maximum)/2 + shift)
            precondition(picked?.0 == body.id && picked?.1 != nil)
            let corner = SIMD3(body.minimum.x+0.05,body.minimum.y,(body.minimum.z+body.maximum.z)/2)
            click(corner + shift,.option)
            precondition(picked?.0 == body.id && picked?.2 != nil && picked?.2 == body.nearestEdge(to: corner,within: 1))
        }
        view.draw(in: view)
        view.offsets = directions.mapValues { $0*0 }
        view.redraw()
        precondition(view.offsets.values.allSatisfy { $0 == .zero })
        precondition(view.overlay.center == center && view.overlay.scale == scale)
        view.load([])
        view.offsets = [:]
        view.orient("Ajustar")

        let after = try state(), sameOverlap = try Kernel.overlap(store.project,bodies[0].id,bodies[1].id)
        precondition(before == after && overlap == sameOverlap)
        precondition(store.revision == revision && store.selectionIDs == selection && store.dirty == dirty && store.canUndo && !store.canRedo)
        precondition(zip(store.bodies,bodies).allSatisfy { $0.volume == $1.volume && $0.minimum == $1.minimum && $0.maximum == $1.maximum })
        print("Exploded view offsets, picking, framing and unchanged document passed.")
    }

    @MainActor
    static func checkHandles(_ view: MetalViewport, body: Body) {
        let window = NSWindow(contentRect: view.bounds,styleMask: .borderless,backing: .buffered,defer: false)
        window.contentView = view
        view.overlay.showAxes = true
        view.orient("Superior")
        precondition(view.overlay.handles.map(\.index) == [0,1])
        view.orient("Isométrica")
        precondition(view.overlay.handles.count == 3)
        var received: SIMD3<Double>?
        view.onTranslate = { id, vector in
            precondition(id == body.id)
            received = vector
        }
        for handle in view.overlay.handles {
            func event(_ kind: NSEvent.EventType, _ mm: Float) -> NSEvent {
                let p = handle.tip + mm*handle.unit
                let point = view.overlay.convert(CGPoint(x: CGFloat(p.x), y: CGFloat(p.y)),to: nil)
                return NSEvent.mouseEvent(with: kind,location: point,modifierFlags: [.shift],timestamp: 0,
                    windowNumber: window.windowNumber,context: nil,eventNumber: 1,clickCount: 1,pressure: 1)!
            }
            received = nil
            view.mouseDown(with: event(.leftMouseDown,0))
            view.mouseDragged(with: event(.leftMouseDragged,5.3))
            precondition(view.overlay.translation[handle.index] == 5)
            view.mouseUp(with: event(.leftMouseUp,5.3))
            var expected = SIMD3<Double>.zero
            expected[handle.index] = 5
            precondition(received == expected && view.overlay.translation == .zero)
            view.mouseDown(with: event(.leftMouseDown,0))
            view.mouseDragged(with: event(.leftMouseDragged,-3))
            view.cancelOperation(nil)
            precondition(view.overlay.translation == .zero)
        }
        view.overlay.showAxes = false
        precondition(view.overlay.handles.isEmpty)
        print("XYZ drag, snapping, cancellation and hidden axes passed.")
    }

    static func checkAdvanced() throws {
        let square = PolygonSketch(vertices: [SketchVertex(position: [0,0]),SketchVertex(position: [20,0]),
                                             SketchVertex(position: [20,20]),SketchVertex(position: [0,20])])
        var corner = square
        try corner.trimCorner(0,distance: 3)
        precondition(corner.vertices.count == 5 && corner.vertices[1].position == [3,0])
        try corner.extendCorner(0)
        precondition(corner == square)
        var profile = square
        try profile.setSegment(1,rule: .perpendicular,length: 20)
        try profile.setSegment(2,rule: .parallel,length: 20)
        try profile.move(1,to: [18,3])
        try profile.solveRelations()
        try profile.validate()
        precondition(abs(dot(profile.vector(0),profile.vector(1))) < 1e-6)
        precondition(abs(dot(profile.vector(1),profile.vector(2))) < 1e-6)
        var tangent = PolygonSketch.slot
        try tangent.setSegment(1,rule: .tangent,length: 10)
        tangent.vertices[1].arcDegrees = 90
        try tangent.solveRelations()
        try tangent.validate()
        precondition(abs(tangent.vector(1).x-tangent.vector(1).y)<0.001)
        let sizes = ProcessInfo.processInfo.environment["FOXIUM_TEST_METRICS"] == "1" ? Metric.allCases : [.m6]
        for size in sizes {
            for part in Fastener.allCases {
                let item = Feature(operation: .hardware(part,size,16))
                let project = Project(features: [item])
                let bodies = try Kernel.bodies(project)
                precondition(bodies.count == 1 && bodies[0].volume > 0)
                precondition(bodies[0].isClosedMesh(),"\(part) M\(size.rawValue)")
                if size == .m6 && part == .bolt {
                    let step = try Kernel.export(project,body: item.id,stl: false,deflection: 0.05)
                    let restored = Feature(operation: .imported(try Kernel.importSTEP(step)))
                    let copy = try Kernel.bodies(Project(features: [restored]))[0]
                    precondition(abs(copy.volume-bodies[0].volume) < 0.1)
                }
            }
        }
        let base = Feature(operation: .box(30,20,10))
        for distance in [-3.0, 3.0] {
            let press = Feature(operation: .press(base.id,6,distance))
            let body = try Kernel.bodies(Project(features: [base,press]))[0]
            precondition(abs(body.volume-600*(10+distance))<0.001)
        }
        let line = Feature(operation: .polygon(PolygonSketch(openPath: true,vertices: [
            SketchVertex(position: [0,0]),SketchVertex(position: [30,0])])))
        let straight = Feature(operation: .sweep(line.id,2))
        let swept = try Kernel.bodies(Project(features: [line,straight]))[0]
        precondition(abs(swept.volume-120*Double.pi)<0.001)
        let pin = Feature(operation: .cylinder(3,10))
        let attach = Feature(operation: .mate(base.id,pin.id,.z,-2))
        var assembly = Project(features: [base,pin,attach])
        let overlap = try Kernel.overlap(assembly,base.id,attach.id)
        precondition(abs(overlap - 18*Double.pi)<0.001)
        assembly.features[0].operation = .box(30,20,20)
        assembly.features[2].operation = .mate(base.id,pin.id,.z,2)
        let moved = try Kernel.bodies(assembly)
        let gap = try Kernel.overlap(assembly,base.id,attach.id)
        precondition(moved.count == 2 && moved[1].minimum.z == 22 && gap == 0)
        let a = Feature(operation: .sketch(.xy,true,0,0,10,0))
        let b = Feature(operation: .sketch(.xy,true,0,0,5,0))
        let transition = Feature(operation: .loft(a.id,b.id,30))
        let document = Project(features: [a,b,transition])
        let loaded = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(document))
        let cone = try Kernel.bodies(loaded)[0]
        precondition(abs(cone.volume - 1750*Double.pi)<0.1)
        let path = Feature(operation: .polygon(.slot))
        let sweep = Feature(operation: .sweep(path.id,1))
        let pipe = try Kernel.bodies(Project(features: [path,sweep]))[0]
        precondition(abs(pipe.volume - (40 + 5*Double.pi)*Double.pi)<0.1)
        print("Loft, sweep, mechanical parts, alignment and interference passed.")
    }

    static func checkConstraints() throws {
        // The counts must not depend on the size or the distance to the origin.
        for scale in [0.01, 1, 100] {
            for origin in [SIMD2<Double>.zero, [5000,-3000]] {
                var line = PolygonSketch(openPath: true,vertices: [
                    SketchVertex(position: origin), SketchVertex(position: origin + [30*scale,40*scale])])
                precondition(line.diagnose() == SketchDiagnosis(freedom: 4))
                line.vertices[0].fixed = true
                precondition(line.diagnose().freedom == 2)
                try line.setSegment(0,rule: .horizontal,length: 50*scale)
                precondition(line.diagnose().freedom == 1)
                line.vertices[0].lockedLength = 50*scale
                precondition(line.diagnose() == SketchDiagnosis(freedom: 0))
                line.vertices[1].fixed = true
                precondition(line.diagnose() == SketchDiagnosis(freedom: 0,dependent: [0]))
                line.vertices[0].lockedLength = 60*scale
                precondition(line.diagnose() == SketchDiagnosis(freedom: nil,conflicting: [0]))
            }
        }

        // Closed profiles include P4 → P1. The redundant length involves only P1 → P2 and its loop.
        var box = PolygonSketch(vertices: [
            SketchVertex(position: [0,0],lockedLength: 20,fixed: true,rule: .horizontal),
            SketchVertex(position: [20,0],rule: .vertical), SketchVertex(position: [20,10],rule: .horizontal),
            SketchVertex(position: [0,10],rule: .vertical)])
        precondition(box.diagnose() == SketchDiagnosis(freedom: 1))
        box.vertices[2].lockedLength = 20
        precondition(box.diagnose() == SketchDiagnosis(freedom: 1,dependent: [0,1,2,3]))
        box.vertices[2].lockedLength = 30
        let before = box
        let conflict = box.diagnose()
        precondition(conflict == SketchDiagnosis(freedom: nil,conflicting: [0,1,2,3]))
        precondition(conflict.lines(for: box)[0].contains("P4 → P1"))
        do {
            try box.solveRelations()
            fatalError("Incompatible cycle accepted")
        } catch { precondition(box == before) }

        func triangle(_ sides: [Double], _ points: [SIMD2<Double>]) -> SketchDiagnosis {
            PolygonSketch(vertices: zip(points,sides).map { SketchVertex(position: $0,lockedLength: $1) }).diagnose()
        }
        precondition(triangle([10,10,30],[[0,0],[10,0],[5,8]]) == SketchDiagnosis(freedom: nil,conflicting: [0,1,2]))
        precondition(triangle([10,10,10],[[0,0],[7,1],[5,3]]).freedom == 3)
        precondition(triangle([10,10,10],[[0,0],[5,0],[9,0]]).freedom == 3)  // Aligned start, solvable.

        // Local count: two aligned lengths between fixed points look mobile and dependent.
        let aligned = PolygonSketch(openPath: true,vertices: [
            SketchVertex(position: [0,0],lockedLength: 5,fixed: true),
            SketchVertex(position: [5,0],lockedLength: 5), SketchVertex(position: [10,0],fixed: true)])
        precondition(aligned.diagnose() == SketchDiagnosis(freedom: 1,dependent: [0,1]))

        // Arcs and other relations are declared, never presented as a total.
        let slot = PolygonSketch.slot
        let partial = slot.diagnose()
        precondition(partial == SketchDiagnosis(freedom: 4,outside: [1,3]))
        precondition(partial.lines(for: slot)[0].hasPrefix("Cálculo parcial"))
        for rule in [SegmentRule.rigid,.parallel,.perpendicular,.tangent,.equal] {
            var other = PolygonSketch.regular(4)
            try other.setSegment(1,rule: rule,length: length(other.vector(1)))
            precondition(other.diagnose() == SketchDiagnosis(freedom: 8,outside: [1]))
        }
        precondition(PolygonSketch().diagnose().freedom == 0)
        let legacy = #"{"plane":0,"vertices":[{"position":[0,0],"rule":"Libre"},{"position":[5,0],"rule":"Libre"},{"position":[0,5],"rule":"Libre"}]}"#
        let old = try JSONDecoder().decode(PolygonSketch.self,from: Data(legacy.utf8))
        precondition(old.diagnose() == SketchDiagnosis(freedom: 6))

        var large = PolygonSketch.regular(128,radius: 100)
        for i in large.vertices.indices { large.vertices[i].lockedLength = length(large.vector(i)) }
        let clock = ContinuousClock()
        var result = SketchDiagnosis()
        let solvable = clock.measure { result = large.diagnose() }
        precondition(result == SketchDiagnosis(freedom: 128))
        var moved = large
        let drag = try clock.measure {
            try moved.move(0,to: [101,1])
            try? moved.solveRelations()
        }
        large.vertices[0].lockedLength = 900
        let failing = clock.measure { result = large.diagnose() }
        precondition(result.freedom == nil && result.conflicting.count == 128)
        var stuck = large
        let rejection = clock.measure { try? stuck.solveRelations() }
        precondition(stuck == large)
        print("Degrees of freedom, dependent and incompatible rules passed. 128 vertices: \(solvable), conflict \(failing), drag \(drag), rejected drag \(rejection).")
    }

    static func checkMachining() throws {
        let box = Feature(operation: .box(60,40,10), finish: .copper)
        let legacy = #"{"plane":0,"vertices":[{"position":[0,0],"rule":"Libre"},{"position":[5,0],"rule":"Libre"},{"position":[0,5],"rule":"Libre"}]}"#
        var old = try JSONDecoder().decode(PolygonSketch.self,from: Data(legacy.utf8))
        try old.orient(0,degrees: 45)
        precondition(abs(old.vector(0).x-old.vector(0).y) < 1e-8)
        let hex = PolygonSketch.regular(6)
        precondition(hex.vertices.count == 6 && abs(length(hex.vector(0))-15)<1e-8)
        for plane in Plane.allCases {
            let ellipse = Feature(operation: .ellipse(plane,0,0,5,8))
            let extrusion = Feature(operation: .twoSided(ellipse.id,3,7))
            let both = try Kernel.bodies(Project(features: [ellipse,extrusion]))[0]
            let axis = 2-Int(plane.rawValue)
            precondition(abs(both.minimum[axis]+7)<0.001 && abs(both.maximum[axis]-3)<0.001)
            precondition(abs(both.volume-400*Double.pi)<0.001)
        }
        let sink = Drilling(u: 30,v: 20,diameter: 4,countersink: 8,columns: 1,rows: 1)
        let sunk = try Kernel.bodies(Project(features: [box,Feature(operation: .drill(box.id,sink))]))[0]
        let removed = Double.pi*(40+32.0/3.0)
        precondition(abs(sunk.volume-24000+removed)<0.001)
        var opened = PolygonSketch.slot
        opened.openings = [[-5,0,2],[5,0,2]]
        var invalid = opened
        invalid.openings[1].x = -4
        do {
            _ = try Kernel.bodies(Project(features: [Feature(operation: .polygon(invalid))]))
            fatalError("Overlapping openings accepted")
        } catch {}
        let opening = Feature(operation: .polygon(opened))
        let body = try Kernel.bodies(Project(features: [opening,Feature(operation: .extrude(opening.id,5))]))[0]
        precondition(abs(body.volume-5*(200+17*Double.pi))<0.001)
        let support = SketchSupport(body: box.id, face: 6)
        let triangles = try Kernel.faceTriangles(Project(features: [box]), support: support)
        precondition(triangles.count == 6 && abs(triangles[0].x) == 30 && abs(triangles[0].y) == 20)
        var slot = PolygonSketch.slot
        slot.support = support
        let sketch = Feature(operation: .polygon(slot))
        for cut in [true,false] {
            let extrude = Feature(operation: .relief(sketch.id,3,cut))
            var project = Project(features: [box, sketch, extrude])
            project = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
            for h in [10.0,15.0] {
                project.features[0].operation = .box(60,40,h)
                let bodies = try Kernel.bodies(project)
                let delta = (200 + 25 * Double.pi) * 3
                precondition(bodies.count == 1 && bodies[0].finish == .copper)
                precondition(abs(bodies[0].volume - (2400*h + (cut ? -delta : delta))) < 0.001)
                precondition(abs(bodies[0].dimensions.z - (cut ? h : h+3)) < 0.001)
            }
        }
        let cylinder = Feature(operation: .cylinder(10,10))
        do {
            _ = try Kernel.faceTriangles(Project(features: [cylinder]), support: SketchSupport(body: cylinder.id,face: 1))
            fatalError("Curved face accepted")
        } catch {}
        var legacyProject = Project(features: [box])
        for version in [1,2,3] {
            legacyProject.schemaVersion = version
            let restored = try Kernel.bodies(legacyProject)
            precondition(restored.count == 1)
        }
        let mirror = Feature(operation: .mirror(box.id,.yz,-5))
        let copies = try Kernel.bodies(Project(features: [box,mirror]))
        precondition(copies.count == 2 && abs(copies[1].maximum.x+10)<0.001)
        let section = Feature(operation: .polygon(PolygonSketch(vertices: [
            SketchVertex(position: [5,0]), SketchVertex(position: [10,0]),
            SketchVertex(position: [10,20]), SketchVertex(position: [5,20])])))
        for angle in [180.0,360.0] {
            let turn = Feature(operation: .revolve(section.id,angle))
            let body = try Kernel.bodies(Project(features: [section,turn]))[0]
            precondition(abs(body.volume - 1500 * Double.pi * angle / 360) < 0.001)
        }
        for layout in Drilling.Layout.allCases {
            let pattern = Drilling(layout: layout,u: 30,v: 20,diameter: 4,columns: 4)
            let drill = Feature(operation: .drill(box.id,pattern))
            let body = try Kernel.bodies(Project(features: [box,drill]))[0]
            let expected = 24000 - (layout == .ring ? 4.0 : 8.0) * 40 * Double.pi
            precondition(abs(body.volume - expected)<0.001)
        }
        do {
            _ = try Drilling(diameter: 10).centers()
            fatalError("Overlapping holes accepted")
        } catch {}
        print("Face sketches, arcs, slots, relief, cuts, mirror, revolution and drilling passed.")
    }

    @MainActor
    static func main() async throws {
        let grid = SketchGrid(size: CGSize(width: 200, height: 100), u: 0, v: 0, width: 20, height: 10)
        let cursor = grid.point(u: -2.4, v: 3.6)
        let snapped = grid.position(at: cursor, step: 1)
        precondition(snapped.0 == -2 && snapped.1 == 4)
        let exact = grid.position(at: cursor, step: 0)
        precondition(abs(exact.0 + 2.4) < 1e-9 && abs(exact.1 - 3.6) < 1e-9)
        precondition(SketchGrid.readableStep(for: 0.31) == 0.5)
        for plane in Plane.allCases {
            try await checkExtrusionPreview(plane, circle: false)
            try await checkExtrusionPreview(plane, circle: true)
        }
        let boxRequest = PartProposal(kind: .box, widthMm: 60, lengthMm: 40, heightMm: 10)
        let proposed = try boxRequest.feature(body: nil)
        precondition(proposed.operation == .box(60,40,10))
        do {
            _ = try PartProposal(kind: .hole, diameterMm: 4).feature(body: UUID())
            fatalError("Incomplete hole accepted")
        } catch {}
        if ProcessInfo.processInfo.environment["FOXIUM_TEST_AI"] == "1" {
            let generated = try await PartProposal.request("Crea una caja de 60 mm de ancho, 40 mm de largo y 10 mm de altura.")
            let box = try generated.feature(body: nil)
            precondition(box.operation == proposed.operation)
            print("Local assistant Spanish box passed.")
        }
        let plate = Feature(operation:.box(60,40,10))
        let bore = Feature(operation:.hole(plate.id,.xy,30,20,8))
        let drawingProject = Project(features:[plate,bore])
        let drawing = try Kernel.drawing(drawingProject,body:bore.id,sectionY:20)
        precondition(drawing.views.count == 4 && drawing.views[1].contains { $0.hidden == 1 })
        let top = String(decoding:drawing.dxf(view:0),as:UTF8.self)
        precondition(top.components(separatedBy:"\nCIRCLE\n").count == 2)
        precondition(top.components(separatedBy:"\nLINE\n").count == 5)
        precondition(drawing.circles[0].count == 1 && abs(drawing.circles[0][0].radius - 4) < 1e-7)
        let annotated = try drawing.pdf(title:"Test",diameter:0,tolerance:0.05)
        let labels = PDFDocument(data:annotated)!.string!
        precondition(labels.contains("Ø8") && labels.contains("± 0.05"))
        do {
            _ = try drawing.pdf(title:"Test",tolerance:-1)
            fatalError("Negative tolerance accepted")
        } catch {}
        print("DXF native circle and PDF diameter and tolerances passed.")
        let section = drawing.views[3]
        precondition(section.count == 8 && section.allSatisfy { max($0.x1,$0.x2) <= 26.0001 || min($0.x1,$0.x2) >= 33.9999 })
        var strokes = 0
        TechnicalDrawing.hatch(section,spacing:3) { a,b in
            precondition(b.x <= 26.0001 || a.x >= 33.9999)
            strokes += 1
        }
        precondition(strokes > 8)
        let dxf = String(decoding:drawing.dxf(view:3),as:UTF8.self)
        precondition(dxf.contains("$INSUNITS\n70\n4\n") && dxf.components(separatedBy:"\nLINE\n").count == 9)
        precondition(dxf.contains("SECCION") && dxf.contains("60.0") && dxf.hasSuffix("0\nEOF\n"))
        let pdf = try drawing.pdf(title:"Placa")
        let doc = PDFDocument(data:pdf)!
        precondition(doc.pageCount == 1 && abs(doc.page(at:0)!.bounds(for:.mediaBox).width - 842) < 1)
        precondition(doc.string?.contains("Placa") == true)
        let plain = try Kernel.drawing(drawingProject,body:bore.id,sectionY:nil)
        precondition(plain.views.count == 3)
        do {
            _ = try Kernel.drawing(drawingProject,body:bore.id,sectionY:55)
            fatalError("Section outside body accepted")
        } catch {}
        for paper in DrawingPaper.allCases {
            let bytes = try drawing.pdf(title:"Test",paper:paper)
            let sheet = PDFDocument(data:bytes)!
            let rect = sheet.page(at:0)!.bounds(for:.mediaBox)
            precondition(abs(rect.width*25.4/72-paper.size.0)<0.5 && abs(rect.height*25.4/72-paper.size.1)<0.5)
            precondition(sheet.string?.contains(paper.rawValue) == true)
        }
        try checkEngineering()
        try await checkMaterials()
        try checkConstraints()
        try checkSheet()
        try await checkTransmission()
        try await checkMechanisms()
        try await checkExplosion()
        try checkAdvanced()
        try checkMachining()
        try await checkPolygon()
        try checkBars()
        try await checkModeling()
        try await checkDetails()
        try await checkSurfaces()
        try await checkDocuments()
        try await checkAgentExport()
        try checkToolpath()
        if MTLCreateSystemDefaultDevice() != nil {
            let viewport = MetalViewport()
            precondition(viewport.isAccessibilityElement() && viewport.accessibilityLabel() == "Modelo 3D")
            precondition(viewport.canRender, "The Metal pipeline could not be initialized.")
            viewport.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
            let sample = try Kernel.bodies(Project(features: [Feature(operation: .box(60, 40, 10))]))
            viewport.load(sample)
            viewport.selected = [sample[0].id]
            viewport.overlay.showDimensions = true
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 480,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            for preset in ["Frontal", "Posterior", "Superior", "Inferior", "Lateral", "Izquierda"] {
                viewport.orient(preset)
                viewport.overlay.draw(viewport.overlay.bounds)
                precondition(viewport.overlay.preset(at: CGPoint(x: 579, y: 419)) == preset, preset)
            }
            NSGraphicsContext.restoreGraphicsState()
            checkHandles(viewport,body: sample[0])
            print("Metal pipeline, dimensions and navigation cube passed.")
        }

        let store = Workspace()
        store.startAgent()
        guard let transport = store.session else { fatalError(store.issue ?? "MCP session failed") }
        defer { store.stopAgent() }
        let helper = ProcessInfo.processInfo.environment["FOXIUM_TEST_HELPER"] ?? ""
        if FileManager.default.isExecutableFile(atPath: helper) {
            let status: Int32 = try await withCheckedThrowingContinuation { continuation in
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
                process.arguments = ["python3", "tests/mcp_stdio.py", helper]
                var env = ProcessInfo.processInfo.environment
                env["FOXIUM_SOCKET"] = transport.path
                env["FOXIUM_TOKEN"] = transport.token
                process.environment = env
                process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
                do { try process.run() }
                catch { continuation.resume(throwing: error) }
            }
            precondition(status == 0, "MCP transport check failed.")
        }
        store.stopAgent()
        store.startAgent()
        guard let session = store.session else { fatalError("Missing local test session") }
        let operations = try JSONDecoder().decode([AgentOperation].self,
                                                  from: Data(contentsOf: URL(fileURLWithPath: "tests/plate.json")))
        func request(_ tool: String, token: String = session.token, base: Int? = nil,
                     document: UUID? = nil, key: String? = nil, plan: UUID? = nil, commands: [AgentOperation]? = nil) -> AgentRequest {
            AgentRequest(token: token, tool: tool, documentId: document ?? store.project.documentId, bodyId: nil,
                         baseRevision: base, requestId: key, planId: plan, operations: commands, format: nil, buildVolumeMm: nil)
        }
        let denied = await store.agentCall(request("get_document_summary", token: "wrong"))
        precondition(denied.error == "NOT_AUTHORIZED")
        let foreign = await store.agentCall(request("get_document_summary", document: UUID()))
        precondition(foreign.error == "NOT_AUTHORIZED")
        let proposal = request("propose_design", base: store.revision, key: "plate", commands: operations)
        let reply = await store.agentCall(proposal)
        precondition(reply.status == "pending_approval", reply.error ?? "")
        precondition(store.project.features.isEmpty && store.bodies.isEmpty && store.revision == 0)
        let expected = 40000 - 360 * Double.pi
        precondition(abs((reply.measurements?.first?.volumeMm3 ?? 0) - expected) < 0.04)
        let retry = await store.agentCall(proposal)
        precondition(retry.planId == reply.planId)
        let opened = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(store.project.applying(operations)))
        let reopened = try Kernel.bodies(opened)
        precondition(abs(reopened[0].volume - expected) < 0.04)
        precondition(reopened[0].isClosedMesh())
        store.resolveAgent(approve: false)
        let status = await store.agentCall(request("get_plan_status", plan: reply.planId))
        precondition(status.status == "discarded" && store.preview == nil && store.revision == 0)

        let invalid = try JSONDecoder().decode([AgentOperation].self, from: Data("[{\"type\":\"create_box\",\"widthMm\":-1,\"lengthMm\":1,\"heightMm\":1}]".utf8))
        let bad = await store.agentCall(request("propose_design", base: 0, key: "bad", commands: invalid))
        precondition(bad.error?.hasPrefix("INVALID_GEOMETRY") == true && store.project.features.isEmpty)

        let pending = await store.agentCall(request("propose_design", base: 0, key: "obsolete", commands: operations))
        precondition(pending.status == "pending_approval")
        store.apply(Feature(operation: .box(60, 40, 10)))
        while store.busy { try await Task.sleep(for: .milliseconds(10)) }
        precondition(store.revision == 1 && store.bodies.count == 1)
        let obsolete = await store.agentCall(request("get_plan_status", plan: pending.planId))
        precondition(obsolete.status == "stale_revision" && store.preview == nil)
        let stale = await store.agentCall(request("propose_design", base: 0, key: "late", commands: operations))
        precondition(stale.error == "STALE_REVISION")
        store.moveHistory(back: true)
        while store.busy { try await Task.sleep(for: .milliseconds(10)) }
        precondition(store.revision == 2 && store.bodies.isEmpty)
        store.moveHistory(back: false)
        while store.busy { try await Task.sleep(for: .milliseconds(10)) }
        precondition(store.revision == 3 && abs(store.bodies[0].volume - 24000) < 0.024)
        let approved = await store.agentCall(request("propose_design", base: 3, key: "approved", commands: operations))
        precondition(approved.status == "pending_approval")
        guard let approvedId = approved.planId else { fatalError("No plan") }
        store.commitLocallyApprovedPlan(approvedId)
        precondition(store.project.features.count == 6 && store.revision == 4)
        store.moveHistory(back: true)
        while store.busy { try await Task.sleep(for: .milliseconds(10)) }
        precondition(store.project.features.count == 1 && store.revision == 5)
        let edit = try JSONDecoder().decode([AgentOperation].self, from: Data("""
        [{"type":"set_parameter","featureId":"\(store.project.features[0].id)","parameter":"height","valueMm":12}]
        """.utf8))
        let change = await store.agentCall(request("propose_design", base: 5, key: "height", commands: edit))
        guard let changeId = change.planId else { fatalError(change.error ?? "No edit plan") }
        precondition(abs((store.preview?.first?.volume ?? 0) - 28800) < 0.03)
        store.stopAgent()
        store.commitLocallyApprovedPlan(changeId)
        precondition(store.pendingAgentPlan == nil && store.preview == nil && store.revision == 5)
        store.startAgent()
        let revoked = await store.agentCall(request("get_document_summary"))
        precondition(revoked.error == "NOT_AUTHORIZED")
        guard let renewed = store.session else { fatalError("No replacement session") }
        let updated = await store.agentCall(request("propose_design", token: renewed.token, base: 5,
                                                   key: "height", commands: edit))
        guard let updatedId = updated.planId else { fatalError(updated.error ?? "No renewed plan") }
        store.commitLocallyApprovedPlan(updatedId)
        precondition(store.revision == 6 && abs(store.bodies[0].volume - 28800) < 0.03)
        for (width, fits) in [(256.0, true), (50.0, false)] {
            let analysis = await store.agentCall(AgentRequest(token: renewed.token, tool: "analyze_printability",
                documentId: store.project.documentId, bodyId: store.bodies[0].id, baseRevision: nil,
                requestId: nil, planId: nil, operations: nil, format: nil, buildVolumeMm: [width, 256, 256]))
            precondition(analysis.meshClosed == true && analysis.fitsBuildVolume == fits)
        }
        print("Workspace, MCP revisions, revocation, parameter edit and printability passed.")
    }
    @MainActor
    static func checkSheet() throws {
        func near(_ a: Double, _ b: Double) -> Bool { abs(a-b) < 1e-8 }
        func solid(_ sheet: SheetBend) throws -> Body {
            try Kernel.bodies(Project(features:[Feature(operation:.bend(sheet))]))[0]
        }
        func rejected(_ sheet: SheetBend, _ reason: String) {
            do {
                _ = try sheet.flatOutline()
                fatalError("Invalid sheet accepted: \(sheet)")
            } catch { precondition(error.localizedDescription.contains(reason),"\(error) \(sheet)") }
        }

        // The single-bend formula from before spans were chained. Results must be bit-identical.
        for sheet in [SheetBend(),SheetBend(a:37.3,b:11.7,thickness:1.3,radius:2.9,k:0.33,angle:133.7),
                      SheetBend(a:0.7,b:91.1,thickness:0.1,radius:0.7,angle:1),SheetBend(angle:179)] {
            let r = sheet.degrees * .pi/180, outer = sheet.radius + sheet.thickness
            let center = SIMD2(sheet.a,outer), radial = SIMD2(sin(r),-cos(r)), tangent = SIMD2(cos(r),sin(r))
            let outside = center + outer*radial, inside = center + sheet.radius*radial
            let vertices = try sheet.profile().vertices
            precondition(vertices == [
                SketchVertex(position:[0,0]), SketchVertex(position:[sheet.a,0],arcDegrees:sheet.degrees),
                SketchVertex(position:outside), SketchVertex(position:outside + sheet.b*tangent),
                SketchVertex(position:inside + sheet.b*tangent), SketchVertex(position:inside,arcDegrees:-sheet.degrees),
                SketchVertex(position:[sheet.a,sheet.thickness]), SketchVertex(position:[0,sheet.thickness])
            ])
            precondition(sheet.flatLength == sheet.a + sheet.b + r*(sheet.radius + sheet.k*sheet.thickness))
        }
        let old = try JSONDecoder().decode(SheetBend.self,from:Data(#"{"a":40,"b":20,"width":30,"thickness":2,"radius":3,"k":0.4}"#.utf8))
        precondition(old == SheetBend() && old.degrees == 90 && old.folds.count == 1)
        precondition(Feature(operation:.bend(old)).title == "Chapa plegada \(90.0.formatted())°")

        let u = SheetBend(second:SheetFold())
        var z = u
        z.second!.down = true
        let restored = try JSONDecoder().decode(Project.self,from:JSONEncoder().encode(Project(features:[Feature(operation:.bend(z))])))
        precondition(restored.features[0].operation == .bend(z))
        // Straight spans plus annular sectors: (90·2 + 2·(π/4)(5²−3²))·30.
        for (sheet,size) in [(u,SIMD3(45.0,30,30)),(z,SIMD3(78.0,30,30))] {
            precondition(near(sheet.flatLength,90 + 3.8 * .pi))
            let body = try solid(sheet)
            precondition(length(body.dimensions - size) < 1e-5,"\(body.dimensions)")
            precondition(abs(body.volume - (180 + 8 * .pi)*30) < 1e-4)
        }
        precondition(near(u.foldCenters[0],40 + 0.95 * .pi) && near(u.foldCenters[1],60 + 2.85 * .pi))
        // Reversing both bends mirrors the part.
        var mirrored = z
        mirrored.down = true
        mirrored.second!.down = false
        let mirror = try solid(mirrored)
        precondition(length(mirror.dimensions - [78,30,30]) < 1e-5 && abs(mirror.volume - (180 + 8 * .pi)*30) < 1e-4)

        // 60° up and 60° down with different radii and K. The last span ends parallel to the first.
        let step = SheetBend(angle:60,second:SheetFold(length:30,degrees:60,radius:5,k:0.5,down:true))
        let offset = try solid(step), turn = Double.pi/3
        precondition(near(step.flatLength,90 + turn*3.8 + turn*6))
        precondition(abs(offset.volume - (180 + turn/2*(16 + 24))*30) < 1e-4)
        let run = 40 + 5*sin(turn) + 20*cos(turn) + 5*sin(turn) + 30
        let rise = 5*(1-cos(turn)) + 20*sin(turn) + 5*(1-cos(turn)) + 2
        precondition(length(offset.dimensions - [run,rise,30]) < 1e-5,"\(offset.dimensions)")

        // Two 135° bends form a right triangle, so span C lands squarely on the inner face of span A.
        let tangency = 3*tan(3 * Double.pi/8), reach = (20 + 2*tangency)/2.squareRoot() - tangency
        func hook(_ c: Double) -> SheetBend {
            SheetBend(a:80,angle:135,second:SheetFold(length:c,degrees:135))
        }
        _ = try solid(hook(reach - 0.01))
        for c in [reach,reach + 1,reach + 20] { rejected(hook(c),"se tocan") }
        // Two 179° turns stack span C onto span A; the same turns in opposite senses do not.
        rejected(SheetBend(angle:179,second:SheetFold(degrees:179)),"se tocan")
        _ = try solid(SheetBend(angle:179,second:SheetFold(degrees:179,down:true)))

        for bad in [Double.nan,.infinity,-.infinity,0,-1,10001] {
            rejected(SheetBend(second:SheetFold(length:bad)),"dimensiones")
            rejected(SheetBend(second:SheetFold(radius:bad)),"dimensiones")
            rejected(SheetBend(b:bad,second:SheetFold()),"dimensiones")
            rejected(SheetBend(second:SheetFold(degrees:bad)),"giro")
        }
        for bad in [Double.nan,-0.1,1.1] { rejected(SheetBend(second:SheetFold(k:bad)),"factor K") }
        rejected(SheetBend(second:SheetFold(degrees:180)),"giro")
        rejected(SheetBend(a:9000,b:1500,second:SheetFold(length:9000,down:true)),"coordenadas")

        let outline = try z.flatOutline(), l = z.flatLength
        precondition(outline == [[0,0],[l,0],[l,30],[0,30]])
        let codes = String(decoding:try z.flatDXF(),as:UTF8.self).components(separatedBy:"\n")
        func values(_ code: String) -> [String] {
            stride(from:0,to:codes.count-1,by:2).filter { codes[$0] == code }.map { codes[$0+1] }
        }
        precondition(values("9").contains("$INSUNITS") && values("70") == ["4"])
        precondition(values("8") == Array(repeating:"CORTE",count:4))
        let starts = zip(values("10"),values("20")).map { SIMD2(Double($0)!,Double($1)!) }
        let ends = zip(values("11"),values("21")).map { SIMD2(Double($0)!,Double($1)!) }
        precondition(starts == outline && ends == Array(outline.dropFirst()) + [outline[0]])
        print("Two-bend sheet: U and Z solids, flat length, contacts, old files and closed DXF passed.")
    }

    static func checkToolpath() throws {
        let rectangle: [SIMD2<Double>] = [[0,0],[60,0],[60,40],[0,40]]
        func path(_ contour: [SIMD2<Double>], closed: Bool = true, diameter: Double = 6, depth: Double = 2,
                  feed: Double = 600, retract: Double = 5) throws -> Toolpath {
            try Toolpath(contour:contour,closed:closed,diameter:diameter,depth:depth,feed:feed,retract:retract)
        }
        // Samples every cut and checks that the tool touches the part without entering it.
        func envelope(_ contour: [SIMD2<Double>], diameter: Double = 6) throws -> SIMD2<Double> {
            let moves = try path(contour,diameter:diameter).moves
            precondition(moves.first!.kind == .travel && moves[1].kind == .plunge && moves.last!.kind == .retract)
            precondition(moves.dropFirst(2).dropLast().allSatisfy { $0.kind == .cut && $0.start.z == -2 && $0.end.z == -2 })
            precondition(moves.allSatisfy { $0.kind != .travel || ($0.start.z == 5 && $0.end.z == 5) })
            precondition(moves[1].start.z == 5 && moves[1].end.z == -2 && moves.last!.start.z == -2 && moves.last!.end.z == 5)
            precondition(zip(moves,moves.dropFirst()).allSatisfy { $0.end == $1.start } && moves[1].end == moves.last!.start)
            let sides = Array(zip(contour,contour.dropFirst() + contour.prefix(1)))
            let area = sides.reduce(0) { $0 + $1.0.x*$1.1.y - $1.0.y*$1.1.x }
            var low = SIMD2(Double.infinity,.infinity), high = -low
            for move in moves where move.kind == .cut {
                for step in 0...50 {
                    let t = Double(step)/50, start = SIMD2(move.start.x,move.start.y), end = SIMD2(move.end.x,move.end.y)
                    var p = start + (end-start)*t
                    if let arc = move.arc {
                        let v = start-arc.center, c = cos(arc.sweep*t), s = sin(arc.sweep*t)
                        p = arc.center + SIMD2(v.x*c-v.y*s,v.x*s+v.y*c)
                        precondition(step < 50 || distance(p,end) < 1e-9)
                    }
                    let gap = sides.map { a,b in distance(p,a + (b-a)*min(max(dot(p-a,b-a)/length_squared(b-a),0),1)) }.min()!
                    precondition(abs(gap - diameter/2) < 1e-9)
                    precondition(sides.contains { a,b in ((b.x-a.x)*(p.y-a.y) - (b.y-a.y)*(p.x-a.x))*area < 0 })
                    low = min(low,p); high = max(high,p)
                }
            }
            return high-low
        }
        for contour in [rectangle,rectangle.reversed(),[[0,0],[30,0],[60,0],[60,40],[0,40]]] as [[SIMD2<Double>]] {
            let size = try envelope(contour), result = try path(contour), cut = 200 + 6 * Double.pi
            precondition(distance(size,[66,46]) < 1e-9)
            precondition(abs(result.cutLength-cut) < 1e-9 && abs(result.feedMinutes-(cut+14)/600) < 1e-12)
        }
        _ = try envelope([[0,0],[50,0],[5,20]],diameter:10)
        let bend = SheetBend(), flat = try envelope(bend.flatOutline())
        precondition(distance(flat,[bend.flatLength+6,bend.width+6]) < 1e-9)

        func rejected(_ text: String, _ make: () throws -> Toolpath) {
            do { _ = try make() }
            catch { precondition(error.localizedDescription.contains(text),error.localizedDescription); return }
            fatalError("Invalid toolpath accepted: \(text)")
        }
        rejected("abierto") { try path(rectangle,closed:false) }
        for bad in [Double.nan,.infinity,-.infinity,0,-1] {
            rejected("diámetro") { try path(rectangle,diameter:bad) }
            rejected("profundidad") { try path(rectangle,depth:bad) }
            rejected("avance") { try path(rectangle,feed:bad) }
            rejected("retirada") { try path(rectangle,retract:bad) }
        }
        rejected("cóncavo") { try path([[0,0],[60,0],[60,20],[20,20],[20,40],[0,40]]) }
        rejected("se cruza") { try path([[0,0],[60,40],[60,0],[0,40]]) }
        let star = (0..<5).map { i in SIMD2(cos(Double(i)*0.8 * .pi),sin(Double(i)*0.8 * .pi))*20 }
        rejected("se cruza") { try path(star) }
        rejected("se cruza") { try path(rectangle + rectangle) }
        rejected("degenerado") { try path([[0,0],[10,0],[5,0]]) }
        for bad in [[],[[0,0],[1,0]],rectangle + [[0,0]],[[0,0],[.nan,0],[0,9]]] as [[SIMD2<Double>]] {
            rejected("puntos válidos") { try path(bad) }
        }
        print("Toolpath: 66 x 46 mm envelope, constant tool radius, safe travel and rejected contours passed.")
    }

    @MainActor
    static func checkMaterials() async throws {
        func near(_ a: Double, _ b: Double) -> Bool { abs(a-b) < 1e-6 }
        func report(_ project: Project) throws -> PartsReport {
            PartsReport(project:project,parts:try Kernel.bodies(project))
        }
        let light = PhysicalMaterial(name:"Ligero, \"A\"\r\nlote 2",density:2,youngModulus:70)
        let heavy = PhysicalMaterial(name:"Denso",density:8)
        let store = Workspace()
        func apply(_ feature: Feature) async throws {
            store.apply(feature)
            while store.busy { try await Task.sleep(for:.milliseconds(10)) }
            precondition(store.issue == nil,store.issue ?? "")
        }
        func history(back: Bool) async throws {
            store.moveHistory(back:back)
            while store.busy { try await Task.sleep(for:.milliseconds(10)) }
        }

        // Two 10 mm cubes, centers X 5 and 25. The copy starts with the inherited material.
        var cube = Feature(operation:.box(10,10,10),finish:.copper)
        var copy = Feature(operation:.transform(cube.id,Placement(x:20,copy:true)))
        try await apply(cube)
        try await apply(copy)
        cube.material = light
        try await apply(cube)
        precondition(store.bodies.allSatisfy { $0.material == light && $0.finish == .copper })
        copy.material = heavy
        try await apply(copy)
        precondition(store.bodies.map(\.material) == [light,heavy])
        try await history(back:true)
        precondition(store.bodies.map(\.material) == [light,light])
        try await history(back:false)
        precondition(store.bodies.map(\.material) == [light,heavy])

        // Save and reopen through the real document path.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:folder) }
        let file = folder.appendingPathComponent("material.foxium")
        store.save(to:file)
        while store.busy { try await Task.sleep(for:.milliseconds(10)) }
        let reopened = Workspace()
        func open(_ url: URL) async throws {
            reopened.open(from:url)
            while reopened.busy { try await Task.sleep(for:.milliseconds(10)) }
        }
        try await open(file)
        precondition(reopened.issue == nil && reopened.bodies.map(\.material) == [light,heavy])

        let assembly = PartsReport(project:reopened.project,parts:reopened.bodies)
        // The uniform value is ignored when every part has a material, even if invalid.
        let totals = assembly.totals(uniform:.nan)!
        precondition(!assembly.needsEstimate && near(totals.mass,10) && length(totals.center-[21,5,5]) < 1e-6)
        precondition(near(assembly.mass(assembly.parts[0],uniform:.nan),2) && near(assembly.mass(assembly.parts[1],uniform:.nan),8))
        let csv = String(decoding:assembly.csv(density:.nan),as:UTF8.self)
        precondition(csv.contains(",\"Ligero, \"\"A\"\"\r\nlote 2\",Material\r\n") && csv.contains(",\"Denso\",Material\r\n"))
        for part in assembly.parts {
            precondition(csv.contains(",\(part.material!.density),\(assembly.mass(part,uniform:.nan)),"))
        }
        let load = assembly.tension(cube.id,force:1000,modulusGPa:assembly.parts[0].material!.youngModulus!)!
        precondition(near(load.stress,10) && near(load.extensionMM,10.0/70000*10))

        cube.material = PhysicalMaterial(name:"Otro",density:3)
        try await apply(cube)
        precondition(store.bodies.map { $0.material?.density } == [3,8])

        // Mixed assembly: only the part without material uses the uniform estimate.
        cube.material = nil
        let other = Feature(operation:.transform(cube.id,Placement(x:20,copy:true)),material:heavy)
        let mixed = try report(Project(features:[cube,other]))
        precondition(mixed.needsEstimate && near(mixed.totals(uniform:2)!.mass,10) && near(mixed.totals(uniform:2)!.center.x,21))
        for bad in [0,-1,Double.nan,.infinity] { precondition(mixed.totals(uniform:bad) == nil) }
        precondition(String(decoding:mixed.csv(density:2),as:UTF8.self).contains(",\"\",Estimación uniforme\r\n"))

        // Later operations keep the material. A union keeps it only when both bodies share it.
        cube.material = light
        let anchor = Feature(operation:.box(5,5,5),material:heavy)
        for operation in [Operation.mirror(cube.id,.yz,-5), .hole(cube.id,.xy,5,5,2), .press(cube.id,6,2),
                          .detail(cube.id,Detail(kind:.chamfer,face:0,edge:0),1), .mate(anchor.id,cube.id,.x,1),
                          .joint(anchor.id,cube.id,Joint(kind:.hinge,referenceCenter:[5,5,5])), .transform(cube.id,Placement(z:5,degrees:30))] {
            let result = Feature(operation:operation)
            let bodies = try Kernel.bodies(Project(features:[cube,anchor,result]))
            precondition(bodies.first { $0.id == result.id }!.material == light,result.title)
            precondition(bodies.first { $0.id == anchor.id }!.material == heavy)
        }
        for tool in [light,heavy,nil] {
            let block = Feature(operation:.box(5,5,20),material:tool)
            func result(_ operation: Operation) throws -> PhysicalMaterial? {
                try Kernel.bodies(Project(features:[cube,block,Feature(operation:operation)]))[0].material
            }
            let cut = try result(.cut(cube.id,block.id)), common = try result(.common(cube.id,block.id))
            let fused = try result(.fuse(cube.id,block.id))
            precondition(cut == light && common == light && fused == (tool == light ? light : nil))
        }

        // Documents from before materials have no such key.
        let old = Data("""
        {"schemaVersion":3,"documentId":"\(UUID())","units":"mm","features":[
        {"id":"\(UUID())","operation":{"box":{"_0":10,"_1":10,"_2":10}},"finish":"Cobre"}]}
        """.utf8)
        let oldFile = folder.appendingPathComponent("old.foxium")
        try old.write(to:oldFile)
        try await open(oldFile)
        precondition(reopened.issue == nil && reopened.bodies.count == 1 && reopened.bodies[0].material == nil)
        let encoded = String(decoding:try JSONEncoder().encode(reopened.project),as:UTF8.self)
        precondition(!encoded.contains("material"))

        for (density,modulus) in [("0","70"),("-2","70"),("1e999","70"),("2","0"),("2","-1")] {
            let text = String(decoding:old,as:UTF8.self).replacingOccurrences(of:"\"finish\"",
                with:"\"material\":{\"name\":\"X\",\"density\":\(density),\"youngModulus\":\(modulus)},\"finish\"")
            let bad = folder.appendingPathComponent("bad.foxium")
            try Data(text.utf8).write(to:bad)
            reopened.issue = nil
            let revision = reopened.revision
            try await open(bad)
            precondition(reopened.issue != nil && reopened.revision == revision,"Accepted \(density), \(modulus)")
        }
        for bad in [0,-1,Double.nan,.infinity] {
            do {
                try PhysicalMaterial(name:"X",density:bad).validate()
                fatalError("Invalid density accepted")
            } catch {}
        }
        print("Materials, inheritance, mass, CSV, undo, reopen and validation passed.")
    }

    @MainActor
    static func checkBars() throws {
        func near(_ a: Double, _ b: Double) -> Bool { abs(a-b) <= 1e-9*max(abs(a),abs(b),1e-3) }
        func rejects(_ bar: BarAnalysis, _ text: String) {
            for calculate in [bar.solve,bar.reference] {
                do {
                    _ = try calculate()
                    fatalError("Invalid bar accepted: \(text)")
                } catch { precondition(error.localizedDescription.contains(text),error.localizedDescription) }
            }
        }
        precondition(BarAnalysis.megapascals(200) == 200_000)
        precondition(BarAnalysis.scope.contains("1D axial"))

        // Acceptance: 10 MPa, 0.005 mm and -1000 N, with the material and section of a real body.
        let steel = PhysicalMaterial(name:"Acero",density:7.85,youngModulus:200)
        let box = Feature(operation:.box(10,10,100),material:steel)
        let project = Project(features:[box]), part = try Kernel.bodies(project)[0]
        let bar = BarAnalysis(feature:box,material:part.material)
        let report = PartsReport(project:project,parts:[part]).tension(box.id,force:1000,modulusGPa:200)!
        for count in [1,10,1000] {
            var bar = bar
            bar.elements = count
            for result in [try bar.solve(),try bar.reference()] {
                precondition(result.nodes.count == count+1 && result.elements.count == count)
                precondition(result.elements.allSatisfy { near($0.stress,10) && near($0.stress,report.stress) })
                precondition(near(result.nodes[count].displacement,0.005) && near(result.nodes[count].displacement,report.extensionMM))
                precondition(near(result.nodes[0].reaction!,-1000) && result.nodes[count].reaction == nil)
            }
        }

        // Both ends fixed, 1000 N at 30 of 100 mm: reactions -700 and -300 N, stresses 7 and -3 MPa.
        var held = bar
        held.fixedEnd = true
        held.loads = [BarLoad(position:30,force:1000)]
        for result in [try held.solve(),try held.reference()] {
            precondition(near(result.nodes[0].reaction!,-700) && near(result.nodes[10].reaction!,-300))
            precondition(near(result.nodes[3].displacement,0.00105) && result.nodes[10].displacement.magnitude < 1e-12)
            precondition(result.elements.allSatisfy { near($0.stress,$0.id < 3 ? 7 : -3) })
        }

        // Every support, several loads (also on supports) and extreme scales against the closed form.
        for (start,end) in [(true,false),(false,true),(true,true)] {
            for scale in [1e-6,1,1e6] {
                var mixed = bar
                mixed.fixedStart = start
                mixed.fixedEnd = end
                mixed.length = 100*scale
                mixed.youngGPa = 200*scale
                mixed.loads = [(0,50),(30,1000),(30,-200),(70,-400),(100,250)].map { BarLoad(position:$0.0*scale,force:$0.1) }
                let fem = try mixed.solve(), exact = try mixed.reference()
                let largest = exact.nodes.map { abs($0.displacement) }.max()!
                for (a,b) in zip(fem.nodes,exact.nodes) {
                    precondition(abs(a.displacement-b.displacement) <= 1e-9*largest)
                    precondition((a.reaction == nil) == (b.reaction == nil) && near(a.reaction ?? 0,b.reaction ?? 0))
                }
                precondition(zip(fem.elements,exact.elements).allSatisfy { near($0.stress,$1.stress) })
                precondition(near(fem.nodes.compactMap(\.reaction).reduce(0,+),-700))
                mixed.fixedStart = false
                mixed.fixedEnd = false
                for count in [1,10,1000] {
                    mixed.elements = count
                    if count == 1 { mixed.loads = [] }
                    rejects(mixed,"no tiene apoyo")
                }
            }
        }

        func changed(_ edit: (inout BarAnalysis) -> Void) -> BarAnalysis { var next = bar; edit(&next); return next }
        for bad in [nil,0,-1,.nan,.infinity] as [Double?] {
            rejects(changed { $0.length = bad },"longitud")
            rejects(changed { $0.area = bad },"área")
            rejects(changed { $0.youngGPa = bad },"módulo de Young")
        }
        rejects(BarAnalysis(feature:box,material:PhysicalMaterial(name:"Sin módulo",density:1)),"Falta el módulo")
        for bad in [nil,.nan,.infinity] as [Double?] {
            rejects(changed { $0.loads[0].force = bad },"finito")
            rejects(changed { $0.loads[0].position = bad },"entre 0")
        }
        for bad in [-1,101.0] { rejects(changed { $0.loads[0].position = bad },"entre 0") }
        rejects(changed { $0.loads[0].position = 35 },"no coincide con un nodo")
        for bad in [0,-1,1001] { rejects(changed { $0.elements = bad },"1000 elementos") }
        rejects(changed { $0.loads[0].force = 1e308; $0.area = 1e-300 },"fuera del rango")

        // Only unmodified boxes and cylinders provide a section.
        let rod = BarAnalysis(feature:Feature(operation:.cylinder(5,40)),material:nil)
        precondition(near(rod.area!,25 * .pi) && rod.length == 40 && rod.youngGPa == nil)
        let moved = BarAnalysis(feature:Feature(operation:.transform(box.id,Placement(x:1))),material:steel)
        precondition(moved.area == nil && moved.length == nil && moved.youngGPa == 200)
        print("1D bar elements, supports, reactions and analytic reference passed.")
    }

    @MainActor
    static func checkPolygon() async throws {
        var profile = PolygonSketch(vertices: [
            SketchVertex(position: [0, 0], rule: .horizontal),
            SketchVertex(position: [60, 0], rule: .vertical),
            SketchVertex(position: [60, 40], rule: .horizontal),
            SketchVertex(position: [0, 40], rule: .vertical)
        ])
        try profile.setSegment(0, rule: .horizontal, length: 50)
        precondition(profile.vertices[2].position == [50, 40])
        try profile.move(2, to: [55, 42])
        precondition(profile.vertices[1].position == [55, 0] && profile.vertices[3].position == [0, 42])
        try profile.setSegment(2, rule: .rigid, length: 55)
        let prior = profile
        do {
            try profile.setSegment(0, rule: .horizontal, length: 60)
            fatalError("Conflicting constraint accepted")
        } catch { precondition(profile == prior) }
        for plane in Plane.allCases {
            profile.plane = plane
            var sketch = Feature(operation: .polygon(profile))
            let extrusion = Feature(operation: .extrude(sketch.id, 5))
            let store = Workspace()
            func wait() async throws {
                while store.busy { try await Task.sleep(for: .milliseconds(10)) }
            }
            store.apply(sketch)
            try await wait()
            store.apply(extrusion)
            try await wait()
            precondition(abs(store.bodies[0].volume - 11550) < 0.01)
            var edited = profile
            try edited.setSegment(1, rule: .vertical, length: 30)
            sketch.operation = .polygon(edited)
            store.apply(sketch)
            try await wait()
            let data = try JSONEncoder().encode(store.project)
            let reopened = try JSONDecoder().decode(Project.self, from: data)
            precondition(reopened.features[0].operation == .polygon(edited))
            let output = try Kernel.bodies(reopened)
            precondition(abs(output[0].volume - 8250) < 0.01 && output[0].isClosedMesh())
            let revision = store.revision
            edited.vertices[0].position.y = 4
            sketch.operation = .polygon(edited)
            store.apply(sketch)
            try await wait()
            precondition(store.issue != nil && store.revision == revision)
            store.moveHistory(back: true)
            try await wait()
            precondition(abs(store.bodies[0].volume - 11550) < 0.01)
        }
        print("Polygon dimensions, constraint propagation, conflicts, extrusion and history passed.")
    }

    @MainActor
    static func checkSurfaces() async throws {
        func net(_ raised: Double = 0) -> [FXVector] {
            (0..<16).map { i in
                let column = Double(i%4), row = Double(i/4)
                return FXVector(x: column*20,y: row*20,z: column*10 + (i == 5 ? raised : 0))
            }
        }
        weak var released: Surface?
        let flat: Body = try {
            let surface = try Surface(net(),rows: 4,columns: 4)
            released = surface
            return try surface.preview()
        }()
        precondition(released == nil && flat.vertices.allSatisfy { abs($0.z-$0.x/2) < 1e-4 })
        let raised = try Surface(net(30),rows: 4,columns: 4).preview()
        let peak = raised.vertices.map { $0.z-$0.x/2 }.max()!
        precondition(abs(peak-480/81) < 0.1) // Bernstein: 30 * (4/9)^2
        precondition(raised.volume == 0 && raised.material == nil && !raised.isClosedMesh())
        let steep = (0..<256).map { i -> FXVector in
            let column = i%16, row = i/16
            return FXVector(x: Double(column)*20,y: Double(row)*20,z: (column+row).isMultiple(of: 2) ? 1000 : -1000)
        }
        let start = Date()
        _ = try Surface(steep,rows: 16,columns: 16).preview()
        precondition(Date().timeIntervalSince(start) < 20,"A steep net must not block the geometry queue")
        let invalid: [([FXVector],Int,Int)] = [(Array(net().dropLast()),4,4),(net(),4,5),([],0,0),(net(),1,16),(net(),Int.max,2),
                                      (net(.nan),4,4),(net(.infinity),4,4),(net().map { _ in FXVector() },4,4)]
        for (points,rows,columns) in invalid {
            do { _ = try Surface(points,rows: rows,columns: columns); fatalError("Invalid control net accepted") }
            catch { precondition(!error.localizedDescription.isEmpty) }
        }
        // The sheet meshes its default net by itself, on Kernel.queue.
        let host = NSHostingView(rootView: SurfacePreview())
        host.frame = CGRect(x: 0,y: 0,width: 890,height: 680)
        let window = NSWindow(contentRect: host.frame,styleMask: .borderless,backing: .buffered,defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        func viewport(_ view: NSView) -> MetalViewport? {
            view as? MetalViewport ?? view.subviews.lazy.compactMap(viewport).first
        }
        for _ in 0..<500 where viewport(host)?.overlay.center != SIMD3(30,30,0) {
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(viewport(host)?.overlay.center == SIMD3(30,30,0))
        // An open surface must be painted from both sides.
        if let view = viewport(host), view.canRender {
            view.framebufferOnly = false
            view.showGrid = false
            for preset in ["Superior","Inferior"] {
                view.orient(preset)
                guard let texture = view.currentDrawable?.texture else { fatalError("Missing drawable") }
                view.draw(in: view)
                var pixel = [UInt8](repeating: 0,count: 4)
                for _ in 0..<200 where pixel[1] < 60 {
                    try await Task.sleep(for: .milliseconds(10))
                    texture.getBytes(&pixel,bytesPerRow: 4,from: MTLRegionMake2D(texture.width/2,texture.height/2,1,1),mipmapLevel: 0)
                }
                precondition(pixel[1] >= 60,"Surface hidden from \(preset): \(pixel)")
            }
        }
        window.close()
        try await checkMetalSheet()
        print("Open NURBS surface: flat and raised nets, release, rejection, sheet and two-sided drawing passed.")
    }

    /// Reads the pixels on screen: a drawable is painted even when its sheet never shows it.
    @MainActor
    static func checkMetalSheet() async throws {
        final class Flag: ObservableObject { @Published var on = false }
        struct Root: View {
            @ObservedObject var flag: Flag
            var body: some View { Color.gray.metalSheet(isPresented: $flag.on) { SurfacePreview() } }
        }
        typealias Capture = @convention(c) (CGRect,UInt32,UInt32,UInt32) -> Unmanaged<CGImage>?
        let capture = dlsym(UnsafeMutableRawPointer(bitPattern: -2),"CGWindowListCreateImage").map { unsafeBitCast($0,to: Capture.self) }
        func green(_ window: NSWindow) -> Bool? {
            guard let image = capture?(.null,8,UInt32(window.windowNumber),1)?.takeRetainedValue() else { return nil }
            let bitmap = NSBitmapImageRep(cgImage: image)
            guard let color = bitmap.colorAt(x: bitmap.pixelsWide/2,y: bitmap.pixelsHigh*7/20)?.usingColorSpace(.deviceRGB) else { return nil }
            return color.greenComponent > 0.4 && color.greenComponent > color.redComponent+0.1
        }
        let flag = Flag()
        let window = NSWindow(contentRect: CGRect(x: 0,y: 0,width: 900,height: 700),styleMask: .titled,backing: .buffered,defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Root(flag: flag))
        window.orderFront(nil)
        for _ in 0..<2 {
            flag.on = true
            for _ in 0..<300 where window.attachedSheet == nil { try await Task.sleep(for: .milliseconds(10)) }
            guard let sheet = window.attachedSheet else { fatalError("The Metal sheet did not open") }
            var shown = green(sheet)
            for _ in 0..<100 where shown == false {
                try await Task.sleep(for: .milliseconds(50))
                shown = green(sheet)
            }
            if shown == nil { print("Metal sheet: screen capture unavailable, pixels not checked.") }
            precondition(shown != false,"The Metal sheet is empty on screen")
            let escape = NSEvent.keyEvent(with: .keyDown,location: .zero,modifierFlags: [],timestamp: 0,windowNumber: sheet.windowNumber,
                                          context: nil,characters: "\u{1b}",charactersIgnoringModifiers: "\u{1b}",isARepeat: false,keyCode: 53)!
            precondition(sheet.performKeyEquivalent(with: escape))
            for _ in 0..<300 where window.attachedSheet != nil || flag.on { try await Task.sleep(for: .milliseconds(10)) }
            precondition(window.attachedSheet == nil && !flag.on,"The Metal sheet did not close")
        }
        window.close()
    }

    @MainActor
    static func checkDetails() async throws {
        let store = Workspace()
        func wait() async throws {
            while store.busy { try await Task.sleep(for: .milliseconds(10)) }
        }
        let box = Feature(operation: .box(60, 40, 10), finish: .jade)
        store.apply(box)
        try await wait()
        let body = store.bodies[0]
        guard let edge = body.nearestEdge(to: SIMD3(0, 0, 5), within: 0.1),
              let top = stride(from: 0, to: body.vertices.count, by: 3).first(where: { i in
                  body.vertices[i...i+2].allSatisfy { $0.z == 10 }
              }) else { fatalError("Box selection failed") }
        let face = body.vertices[top].face + 1
        precondition(body.nearestEdge(to: SIMD3(30,20,10), within: 0.1) == nil)
        for (kind, volume) in [(DetailKind.fillet, 24000 - 10*(4-Double.pi)), (.chamfer, 23980), (.shell, 7872)] {
            let selection = Detail(kind: kind, face: kind == .shell ? face : 0, edge: kind == .shell ? 0 : edge)
            let feature = Feature(operation: .detail(box.id, selection, 2))
            store.previewFeature(feature)
            try await wait()
            guard let preview = store.featurePreview?.first else { fatalError(store.issue ?? "Missing preview") }
            precondition(abs(preview.volume - volume) < 0.03 && preview.isClosedMesh())
            precondition(store.project.features.count == 1 && store.bodies[0].id == box.id)
            store.apply(feature)
            try await wait()
            precondition(store.featurePreview == nil && store.bodies[0].finish == .jade)
            let data = try JSONEncoder().encode(store.project)
            let restored = try Kernel.bodies(JSONDecoder().decode(Project.self, from: data))
            precondition(abs(restored[0].volume - volume) < 0.03)
            store.moveHistory(back: true)
            try await wait()
            precondition(store.bodies[0].id == box.id)
        }
        store.moveHistory(back: false)
        try await wait()
        let revision = store.revision
        var edit = store.project.features[1]
        let shell = Detail(kind: .shell, face: face, edge: 0)
        edit.operation = .detail(box.id, shell, 15)
        store.apply(edit)
        try await wait()
        precondition(store.issue != nil && store.revision == revision && abs(store.bodies[0].volume - 7872) < 0.03)
        edit.operation = .detail(box.id, shell, 1)
        store.issue = nil
        store.apply(edit)
        try await wait()
        precondition(store.issue == nil && abs(store.bodies[0].volume - 4164) < 0.03)
        let step = try Kernel.export(store.project, body: edit.id, stl: false, deflection: 0.05)
        let imported = try Kernel.importSTEP(step)
        let reopened = try Kernel.bodies(Project(features: [Feature(operation: .imported(imported))]))
        precondition(abs(reopened[0].volume - 4164) < 0.03)
        print("Edge picking, fillet, chamfer, shell, edit recovery and STEP passed.")
    }

    @MainActor
    static func checkModeling() async throws {
        let store = Workspace()
        func wait() async throws {
            while store.busy { try await Task.sleep(for: .milliseconds(10)) }
            precondition(store.issue == nil, store.issue ?? "")
        }
        let box = Feature(operation: .box(60, 40, 10), finish: .copper)
        let copy = Feature(operation: .transform(box.id, Placement(x: 30, copy: true)))
        store.apply(box)
        try await wait()
        precondition(store.bodies[0].outlines.count == 24)
        store.previewFeature(copy)
        try await wait()
        precondition(store.featurePreview?.count == 2 && store.bodies.count == 1)
        store.apply(copy)
        try await wait()
        precondition(store.bodies.count == 2 && store.bodies.allSatisfy { $0.finish == .copper })
        store.select([box.id, copy.id])
        precondition(store.selectionIDs == [copy.id, box.id])
        store.apply(Feature(operation: .transform(copy.id, Placement(z: 7, degrees: 90))))
        try await wait()
        precondition(store.selectionIDs.count == 2 && store.project.features.count == 4)
        for body in store.bodies {
            precondition(abs(body.minimum.z - 7) < 0.001 && abs(body.dimensions.x - 40) < 0.001)
        }
        store.moveHistory(back: true)
        try await wait()
        precondition(store.project.features.count == 2 && store.bodies.allSatisfy { abs($0.minimum.z) < 0.001 })
        for op in [Operation.fuse(box.id, copy.id), .common(box.id, copy.id), .cut(box.id, copy.id)] {
            store.apply(Feature(operation: op))
            try await wait()
            let data = try JSONEncoder().encode(store.project)
            let restored = try Kernel.bodies(JSONDecoder().decode(Project.self, from: data))
            let volume = op == .fuse(box.id, copy.id) ? 36000.0 : 12000.0
            precondition(restored.count == 1 && abs(restored[0].volume - volume) < 0.01)
            precondition(restored[0].finish == .copper && restored[0].isClosedMesh())
            store.moveHistory(back: true)
            try await wait()
        }
        store.apply(Feature(id: copy.id, operation: .transform(box.id, Placement(x: 100, copy: true))))
        try await wait()
        let revision = store.revision
        store.apply(Feature(operation: .fuse(box.id, copy.id)))
        while store.busy { try await Task.sleep(for: .milliseconds(10)) }
        precondition(store.issue != nil && store.revision == revision && store.bodies.count == 2)
        print("Transforms, multi-selection, outlines, appearance, booleans and recovery passed.")
    }

    @MainActor
    static func checkAgentExport() async throws {
        var clock = Date()
        let store = Workspace(now: { clock })
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { store.stopAgent(); try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Export.step")
        let box = Feature(operation: .box(60, 40, 10))
        store.apply(box)
        while store.busy { try await Task.sleep(for: .milliseconds(10)) }
        store.selected = nil
        store.startAgent()
        guard let session = store.session else { fatalError(store.issue ?? "Missing session") }
        func propose(_ key: String) async -> AgentReply {
            await store.agentCall(AgentRequest(token: session.token, tool: "propose_export",
                documentId: store.project.documentId, bodyId: box.id, baseRevision: 1,
                requestId: key, planId: nil, operations: nil, format: "step", buildVolumeMm: nil))
        }
        for status in ["discarded", "expired", "error", "applied"] {
            let reply = await propose(status)
            guard let id = reply.planId else { fatalError(reply.error ?? "Missing export plan") }
            precondition(reply.status == "pending_approval" && !FileManager.default.fileExists(atPath: file.path))
            if status == "expired" { clock.addTimeInterval(120) }
            let target = status == "error" ? folder : file
            store.commitLocallyApprovedPlan(id, destination: status == "discarded" ? nil : target)
            if store.busy {
                let concurrent = await propose("concurrent")
                precondition(concurrent.error == "BUSY")
            }
            while store.busy { try await Task.sleep(for: .milliseconds(10)) }
            let retry = await propose(status)
            precondition(retry.planId == id && retry.status == status)
            precondition((store.issue != nil) == (status == "error"))
            store.issue = nil
            precondition(store.selected == nil && store.revision == 1 && store.pendingAgentPlan == nil)
            precondition(FileManager.default.fileExists(atPath: file.path) == (status == "applied"))
        }
        _ = try Kernel.importSTEP(Kernel.read(file))
        let pending = await propose("session")
        precondition(pending.status == "pending_approval")
        clock = session.expires
        let denied = await propose("session")
        precondition(denied.error == "NOT_AUTHORIZED" && store.session == nil && store.pendingAgentPlan == nil)
        print("MCP export cancellation, expiry, write errors, concurrency and retry passed.")
    }

    @MainActor
    static func checkDocuments() async throws {
        let store = Workspace()
        defer { store.stopAgent() }
        func waitForWork(expectError: Bool = false) async throws {
            while store.busy { try await Task.sleep(for: .milliseconds(10)) }
            precondition((store.issue != nil) == expectError, store.issue ?? "Expected a file error")
            store.issue = nil
        }
        func checkPlate(_ width: Double = 60) {
            precondition(store.bodies.count == 1)
            let body = store.bodies[0]
            precondition(simd_length_squared(body.dimensions - SIMD3(width, 40, 10)) < 1e-6)
            precondition(abs(body.volume - (width * 400 - 160 * Double.pi)) < 0.03)
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Placa.foxium")
        let copy = folder.appendingPathComponent("Copia.foxium")
        let step = folder.appendingPathComponent("Placa.step")
        let sketch = Feature(operation: .sketch(.xy, false, 0, 0, 60, 40))
        let extrusion = Feature(operation: .extrude(sketch.id, 10))
        let hole = Feature(operation: .hole(extrusion.id, .xy, 30, 20, 8))
        for feature in [sketch, extrusion, hole] {
            store.apply(feature)
            try await waitForWork()
        }
        checkPlate()
        store.apply(Feature(id: sketch.id, operation: .sketch(.xy, false, 0, 0, 64, 40)))
        try await waitForWork()
        checkPlate(64)
        for back in [true, false, true] {
            store.moveHistory(back: back)
            try await waitForWork()
            checkPlate(back ? 60 : 64)
        }
        store.save(to: file)
        try await waitForWork()
        precondition(!store.dirty && store.location == file)
        store.moveHistory(back: false)
        try await waitForWork()
        let revision = store.revision
        store.save(to: folder)
        try await waitForWork(expectError: true)
        var incompatible = store.project
        incompatible.schemaVersion += 1
        for data in [Data("{".utf8), try JSONEncoder().encode(incompatible)] {
            try data.write(to: copy)
            store.open(from: copy)
            try await waitForWork(expectError: true)
            precondition(store.dirty && store.location == file && store.revision == revision && store.canUndo)
            checkPlate(64)
        }
        try Kernel.read(file).write(to: copy)
        store.startAgent()
        precondition(store.session != nil, store.issue ?? "Session missing")
        store.open(from: copy)
        try await waitForWork()
        precondition(store.session == nil && store.location == copy && !store.dirty)
        precondition(!store.canUndo && !store.canRedo && store.selected == hole.id)
        checkPlate()
        let stl = URL(fileURLWithPath: CommandLine.arguments[1])
        for destination in [folder, step, stl] {
            var success: Bool?
            store.export(to: destination, body: hole.id, stl: destination == stl, deflection: 0.05) { success = $0 }
            try await waitForWork(expectError: destination == folder)
            precondition(success == (destination != folder))
        }
        store.new()
        store.importSTEP(from: step)
        try await waitForWork()
        checkPlate()
        store.save(to: copy)
        try await waitForWork()
        try FileManager.default.removeItem(at: step)
        store.new()
        store.open(from: copy)
        try await waitForWork()
        checkPlate()
        print("Document recovery, sketch history, STEP, embedded B-Rep and STL export passed.")
    }

    @MainActor
    static func checkExtrusionPreview(_ plane: Plane, circle: Bool) async throws {
        let store = Workspace()
        let sketch = Feature(operation: .sketch(plane, circle, -3, 7, circle ? 4 : 60, circle ? 0 : 40))
        store.apply(sketch)
        while store.busy { try await Task.sleep(for: .milliseconds(10)) }
        let revision = store.revision
        let extrusion = Feature(operation: .extrude(sketch.id, 10))
        store.previewFeature(extrusion)
        while store.busy { try await Task.sleep(for: .milliseconds(10)) }
        guard let preview = store.featurePreview?.first else { fatalError(store.issue ?? "Missing preview") }
        let expectedVolume = circle ? 160 * Double.pi : 24000
        precondition(abs(preview.volume - expectedVolume) < 0.024)
        let normal = 2 - Int(plane.rawValue)
        var minimum = circle ? [-7.0, 3.0] : [-3.0, 7.0]
        var dimensions = circle ? [8.0, 8.0] : [60.0, 40.0]
        minimum.insert(0, at: normal)
        dimensions.insert(10, at: normal)
        precondition(simd_length_squared(preview.dimensions - SIMD3(dimensions)) < 1e-6)
        precondition(simd_length_squared(SIMD3<Double>(preview.minimum) - SIMD3(minimum)) < 1e-6)
        precondition(store.bodies.isEmpty && store.project.features.count == 1 && store.revision == revision)
        store.clearFeaturePreview()
        precondition(store.featurePreview == nil)
        store.previewFeature(extrusion)
        store.clearFeaturePreview()
        while store.busy { try await Task.sleep(for: .milliseconds(10)) }
        precondition(store.featurePreview == nil)
        store.apply(extrusion)
        while store.busy { try await Task.sleep(for: .milliseconds(10)) }
        precondition(store.bodies.first?.id == extrusion.id && store.project.features.count == 2)
        precondition(store.bodies.first?.dimensions == preview.dimensions)
    }

}
