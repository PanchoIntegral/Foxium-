import Foundation
import FoxiumEngine
import simd

enum CADFailure: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let text): text }
    }
}

enum Plane: Int32, Codable, CaseIterable, Identifiable {
    case xy, xz, yz
    var id: Self { self }
    var title: String { ["XY", "XZ", "YZ"][Int(rawValue)] }
}

enum RotationAxis: String, Codable, CaseIterable {
    case x = "X", y = "Y", z = "Z"
    var index: Int32 { self == .x ? 0 : self == .y ? 1 : 2 }
}

struct Placement: Codable, Equatable {
    var x = 0.0, y = 0.0, z = 0.0
    var axis = RotationAxis.z
    var degrees = 0.0
    var copy = false
}

enum Finish: String, Codable, CaseIterable {
    case steel = "Acero", copper = "Cobre", graphite = "Grafito", jade = "Jade", blue = "Azul"
    var color: SIMD3<Float> {
        switch self {
        case .steel: SIMD3(0.67, 0.78, 0.88)
        case .copper: SIMD3(0.96, 0.56, 0.32)
        case .graphite: SIMD3(0.38, 0.42, 0.50)
        case .jade: SIMD3(0.26, 0.81, 0.64)
        case .blue: SIMD3(0.26, 0.56, 0.98)
        }
    }
}

// Physical properties only. Finish stays purely visual.
struct PhysicalMaterial: Codable, Equatable {
    var name: String
    var density: Double // g/cm³
    var youngModulus: Double? // GPa

    func validate() throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CADFailure.message("Escribe el nombre del material.")
        }
        guard density.isFinite, density > 0 else {
            throw CADFailure.message("La densidad del material debe ser un número positivo en g/cm³.")
        }
        if let youngModulus, !youngModulus.isFinite || youngModulus <= 0 {
            throw CADFailure.message("El módulo de Young debe ser un número positivo en GPa.")
        }
    }
}

enum DetailKind: String, Codable {
    case fillet, chamfer, shell

    var title: String {
        switch self {
        case .fillet: "Redondeo"
        case .chamfer: "Chaflán"
        case .shell: "Vaciado"
        }
    }

    var dimension: String {
        switch self {
        case .fillet: "Radio"
        case .chamfer: "Distancia"
        case .shell: "Espesor"
        }
    }
}

struct Detail: Codable, Equatable {
    let kind: DetailKind
    let face: UInt32
    let edge: UInt32

    var scope: String {
        if kind == .shell { return "Abertura en cara \(face)" }
        if edge != 0 { return "Arista \(edge)" }
        if face != 0 { return "Contorno de cara \(face)" }
        return "Todas las aristas"
    }
}

enum Operation: Codable, Equatable {
    case box(Double, Double, Double)
    case cylinder(Double, Double)
    case sketch(Plane, Bool, Double, Double, Double, Double)
    case ellipse(Plane, Double, Double, Double, Double)
    case polygon(PolygonSketch)
    case extrude(UUID, Double)
    case twoSided(UUID, Double, Double)
    case relief(UUID, Double, Bool)
    case press(UUID, UInt32, Double)
    case loft(UUID, UUID, Double)
    case sweep(UUID, Double)
    case bend(SheetBend)
    case gear(SpurGear)
    case bearing(Bearing)
    case transmission(UUID, UUID, Double)
    case joint(UUID, UUID, Joint)
    case hardware(Fastener, Metric, Double)
    case mate(UUID, UUID, RotationAxis, Double)
    case revolve(UUID, Double)
    case mirror(UUID, Plane, Double)
    case drill(UUID, Drilling)
    case hole(UUID, Plane, Double, Double, Double)
    case transform(UUID, Placement)
    case detail(UUID, Detail, Double)
    case fuse(UUID, UUID)
    case common(UUID, UUID)
    case cut(UUID, UUID)
    case imported(Data)
}

struct Feature: Codable, Identifiable {
    var id = UUID()
    var operation: Operation
    var finish: Finish?
    var material: PhysicalMaterial?
    var title: String {
        switch operation {
        case .box: "Caja"
        case .cylinder: "Cilindro"
        case .sketch(_, let circle, _, _, _, _): circle ? "Círculo" : "Rectángulo"
        case .ellipse: "Elipse"
        case .polygon(let profile): profile.isPath ? "Trayectoria" : (profile.support == nil ? "Perfil libre" : "Boceto en cara")
        case .relief(_, _, let cut): cut ? "Corte extruido" : "Relieve"
        case .press: "Extruir cara"
        case .loft: "Transición"
        case .sweep: "Barrido"
        case .bend(let bend): "Chapa plegada " + bend.folds.map { $0.degrees.formatted() + "°" }.joined(separator:" y ")
        case .bearing: "Rodamiento de bolas"
        case .transmission: "Transmisión"
        case .gear(let gear): "Engranaje · \(gear.teeth) dientes"
        case .joint(_,_,let joint): "Articulación · " + joint.kind.rawValue
        case .hardware(let part, let size, _): "\(part.rawValue) M\(size.rawValue)"
        case .mate: "Ensamblar"
        case .revolve: "Revolución"
        case .mirror: "Simetría"
        case .drill: "Patrón de agujeros"
        case .extrude, .twoSided: "Extrusión"
        case .hole: "Perforación"
        case .detail(_, let detail, _): detail.kind.title
        case .transform(_, let motion): motion.copy ? "Duplicar" : "Transformar"
        case .fuse: "Unión"
        case .common: "Intersección"
        case .cut: "Resta"
        case .imported: "STEP importado"
        }
    }
}

struct Project: Codable {
    static let currentVersion = 4 // 4 adds materials, which older builds would drop on save
    var schemaVersion = Self.currentVersion
    var documentId = UUID()
    var units = "mm"
    var features: [Feature] = []
}

struct Body: Identifiable {
    let id: UUID
    let vertices: [FXVertex]
    let outlines: [FXVertex]
    let finish: Finish
    let material: PhysicalMaterial?
    let minimum: SIMD3<Float>
    let maximum: SIMD3<Float>
    let dimensions: SIMD3<Double>
    let volume: Double
    let centroid: SIMD3<Double>
    var motion: KinematicMotion?
    var raceEnds: (inner: Int,outer: Int,innerLine: Int,outerLine: Int)?
}

private final class Shape {
    let pointer: OpaquePointer
    init(_ pointer: OpaquePointer) { self.pointer = pointer }
    deinit { fx_free_shape(pointer) }
}

private struct MeshEdge: Hashable {
    let start: SIMD3<Float>
    let end: SIMD3<Float>
}

extension Body {
    func nearestEdge(to point: SIMD3<Float>, within tolerance: Float) -> UInt32? {
        var nearest: UInt32?
        var distance = tolerance * tolerance
        for i in stride(from: 0, to: outlines.count, by: 2) {
            let a = outlines[i], b = outlines[i+1]
            let start = SIMD3(a.x, a.y, a.z)
            let delta = SIMD3(b.x, b.y, b.z) - start
            let squared = length_squared(delta)
            guard squared > 0 else { continue }
            let t = min(1, max(0, dot(point - start, delta) / squared))
            let d = length_squared(point - (start + t * delta))
            if d < distance { distance = d; nearest = a.face }
        }
        return nearest
    }

    func isClosedMesh() -> Bool {
        guard !vertices.isEmpty else { return false }
        var edges: Set<MeshEdge> = []
        for index in stride(from: 0, to: vertices.count, by: 3) {
            let triangle = vertices[index..<(index + 3)].map { SIMD3($0.x, $0.y, $0.z) }
            guard Set(triangle).count == 3 else { return false }
            for corner in 0..<3 {
                let edge = MeshEdge(start: triangle[corner], end: triangle[(corner + 1) % 3])
                guard edges.insert(edge).inserted else { return false }
            }
        }
        return edges.allSatisfy { edges.contains(MeshEdge(start: $0.end, end: $0.start)) }
    }
}

enum Kernel {
    static let queue = DispatchQueue(label: "com.foxium.geometry")
    static let maxFileSize = 32 * 1024 * 1024

    private static func failure(_ error: inout FXError) -> CADFailure {
        withUnsafePointer(to: &error.message) {
            $0.withMemoryRebound(to: CChar.self, capacity: 512) {
                .message(String(cString: $0))
            }
        }
    }

    private static func withTemporary<T>(_ action: (URL) throws -> T) throws -> T {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        return try action(folder)
    }

    static func read(_ url: URL) throws -> Data {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size <= maxFileSize else {
            throw CADFailure.message("El archivo debe ser regular y tener como máximo 32 MiB.")
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maxFileSize + 1) ?? Data()
        guard data.count <= maxFileSize else { throw CADFailure.message("El archivo supera 32 MiB.") }
        return data
    }

    static func faceTriangles(_ project: Project, support: SketchSupport) throws -> [SIMD2<Double>] {
        let evaluated = try evaluate(project)
        guard let shape = evaluated.shapes[support.body] else { throw CADFailure.message("Falta el soporte.") }
        var frame = FXFrame(), mesh = FXMesh(), error = FXError()
        guard fx_frame(shape.pointer, support.face, &frame, &error) != 0,
              fx_mesh(shape.pointer, 0.05, &mesh, &error) != 0 else { throw failure(&error) }
        defer { fx_free_mesh(mesh) }
        func xyz(_ p: FXVector) -> SIMD3<Double> { [p.x,p.y,p.z] }
        return UnsafeBufferPointer(start: mesh.vertices, count: mesh.count).compactMap { vertex in
            guard vertex.face + 1 == support.face else { return nil }
            let delta = SIMD3<Double>(SIMD3(vertex.x,vertex.y,vertex.z)) - xyz(frame.origin)
            return SIMD2(dot(delta,xyz(frame.u)), dot(delta,xyz(frame.v)))
        }
    }

    static func overlap(_ project: Project, _ a: UUID, _ b: UUID) throws -> Double {
        let result = try evaluate(project)
        var error = FXError()
        var volume = 0.0
        guard a != b, result.visible.contains(a), result.visible.contains(b),
              let first = result.shapes[a], let second = result.shapes[b] else {
            throw CADFailure.message("Selecciona dos cuerpos distintos.")
        }
        defer { withExtendedLifetime(result) {} }
        guard fx_overlap(first.pointer,second.pointer,&volume,&error) != 0 else { throw failure(&error) }
        return volume
    }

    private static func evaluate(_ project: Project) throws -> (shapes: [UUID: Shape], visible: [UUID], motions: [UUID: KinematicMotion]) {
        guard (1...Project.currentVersion).contains(project.schemaVersion), project.units == "mm", project.features.count <= 128 else {
            throw CADFailure.message("Versión, unidades o cantidad de operaciones incompatibles.")
        }
        var shapes: [UUID: Shape] = [:]
        var motions: [UUID: KinematicMotion] = [:]
        var sketches: [UUID: Operation] = [:]
        var seen: Set<UUID> = []
        var visible: [UUID] = []
        func input(_ id: UUID) throws -> OpaquePointer {
            guard visible.contains(id), let shape = shapes[id] else {
                throw CADFailure.message("Referencia a un cuerpo anterior no disponible.")
            }
            return shape.pointer
        }
        for feature in project.features {
            do {
                guard seen.insert(feature.id).inserted else { throw CADFailure.message("Identificador duplicado.") }
                try feature.material?.validate()
                var error = FXError()
                let pointer: OpaquePointer?
                func center(_ shape: OpaquePointer) throws -> SIMD3<Double> {
                    var m = FXMeasure()
                    guard fx_measure(shape,&m,&error) != 0 else { throw failure(&error) }
                    return (SIMD3(m.min.0,m.min.1,m.min.2)+SIMD3(m.max.0,m.max.1,m.max.2))/2
                }
                switch feature.operation {
                case .box(let x, let y, let z):
                    pointer = fx_box(x, y, z, &error)
                case .cylinder(let r, let h):
                    pointer = fx_cylinder(r, h, &error)
                case .ellipse(_, let u, let v, let a, let b):
                    guard [u,v].allSatisfy({ abs($0) <= 10000 }),
                          [a,b].allSatisfy({ (0.001...10000).contains($0) }) else {
                        throw CADFailure.message("Posición o semiejes fuera de rango.")
                    }
                    sketches[feature.id] = feature.operation
                    continue
                case .sketch(_, let circle, let u, let v, let a, let b):
                    guard [u, v].allSatisfy({ $0.isFinite && abs($0) <= 10000 }),
                          [a, circle ? a : b].allSatisfy({ $0.isFinite && (0.001...10000).contains($0) }) else {
                        throw CADFailure.message("Posición o dimensiones de boceto fuera de rango.")
                    }
                    sketches[feature.id] = feature.operation
                    continue
                case .polygon(let profile):
                    try profile.validate()
                    if let support = profile.support {
                        var frame = FXFrame()
                        guard fx_frame(try input(support.body), support.face, &frame, &error) != 0
                        else { throw failure(&error) }
                    }
                    let valid = profile.isPath
                        ? fx_validate_path(profile.plane.rawValue,profile.points,profile.vertices.count,&error)
                        : fx_validate_polygon(profile.plane.rawValue,profile.points,profile.vertices.count,profile.bores,profile.openings.count,&error)
                    guard valid != 0 else { throw failure(&error) }
                    sketches[feature.id] = feature.operation
                    continue
                case .extrude(let id, let forward), .twoSided(let id, let forward, _):
                    let reverse: Double
                    if case .twoSided(_, _, let depth) = feature.operation {
                        guard depth >= 0.001, forward >= 0.001 else { throw CADFailure.message("Usa profundidades positivas.") }
                        reverse = depth
                    } else { reverse = 0 }
                    let height = forward + reverse
                    let raw: OpaquePointer?
                    let direction: Plane
                    switch sketches[id] {
                    case .ellipse(let plane, let u, let v, let a, let b):
                        direction = plane
                        raw = fx_ellipse(plane.rawValue,u,v,a,b,height,&error)
                    case .sketch(let plane, let circle, let u, let v, let w, let l):
                        direction = plane
                        raw = fx_extrude(plane.rawValue, circle ? 1 : 0, u, v, w, l, height, &error)
                    case .polygon(let profile):
                        guard !profile.isPath, profile.support == nil else { throw CADFailure.message("Usa relieve o corte sobre la cara.") }
                        direction = profile.plane
                        raw = fx_extrude_polygon(profile.plane.rawValue, profile.points, profile.vertices.count, profile.bores, profile.openings.count, height, &error)
                    default: throw CADFailure.message("El boceto de la extrusión no existe.")
                    }
                    if reverse > 0, let raw {
                        defer { fx_free_shape(raw) }
                        pointer = fx_transform(raw,direction == .yz ? -reverse : 0,
                                               direction == .xz ? -reverse : 0,direction == .xy ? -reverse : 0,2,0,&error)
                    } else { pointer = raw }
                case .relief(let id, let depth, let subtract):
                    guard case .polygon(let profile) = sketches[id], let support = profile.support
                    else { throw CADFailure.message("Selecciona un boceto sobre cara.") }
                    pointer = fx_relief(try input(support.body), support.face, profile.points, profile.vertices.count, profile.bores, profile.openings.count,
                                        depth, subtract ? 1 : 0, &error)
                    visible.removeAll { $0 == support.body }
                case .press(let id, let face, let distance):
                    pointer = fx_press(try input(id),face,distance,&error)
                    visible.removeAll { $0 == id }
                case .bend(let bend):
                    let profile = try bend.profile()
                    pointer = fx_extrude_polygon(0,profile.points,profile.vertices.count,nil,0,bend.width,&error)
                case .bearing(let bearing):
                    guard (3...48).contains(bearing.count) else { throw CADFailure.message("Usa entre 3 y 48 bolas.") }
                    pointer = fx_bearing(bearing.bore,bearing.outer,bearing.width,bearing.ball,Int32(bearing.count),&error)
                    motions[feature.id] = .bearing(bearing,.zero)
                case .transmission(let driver, let follower, let angle):
                    _ = try input(driver)
                    let second = try input(follower)
                    guard driver != follower, let first = motions[driver]?.wheel, let wheel = motions[follower]?.wheel,
                          !visible.contains(where: { motions[$0]?.wheel?.driver == follower }) else {
                        throw CADFailure.message("Elige dos engranajes distintos y una segunda rueda libre.")
                    }
                    let target = try wheel.driven(by: first,id: driver,angle: angle)
                    let move = try wheel.placement(to: target,about: center(second))
                    pointer = fx_transform(second,move.x,move.y,move.z,2,move.degrees,&error)
                    motions[feature.id] = .gear(target)
                    visible.removeAll { $0 == follower }
                case .gear(let gear):
                    motions[feature.id] = .gear(GearPose(gear: gear))
                    guard (18...120).contains(gear.teeth) else { throw CADFailure.message("Usa de 18 a 120 dientes.") }
                    pointer = fx_gear(Int32(gear.teeth),gear.module,gear.thickness,gear.bore,&error)
                case .joint(let fixed, let moving, let joint):
                    guard fixed != moving else { throw CADFailure.message("Selecciona dos cuerpos distintos.") }
                    let anchor = try input(fixed), part = try input(moving)
                    let origin = try center(anchor)
                    let motion = try joint.motion(fixed: origin,moving: center(part))
                    motions[feature.id] = .joint(joint,origin+joint.pivotOffset)
                    pointer = fx_transform(part,motion.x,motion.y,motion.z,motion.axis.index,motion.degrees,&error)
                    visible.removeAll { $0 == moving }
                case .hardware(let part, let size, let length):
                    pointer = size.make(part,length: length,error: &error)
                case .loft(let from, let to, let height):
                    guard from != to, let a = sketches[from]?.section, let b = sketches[to]?.section,
                          a.plane == b.plane else { throw CADFailure.message("Elige dos perfiles sin huecos en el mismo plano.") }
                    pointer = fx_loft(a.plane.rawValue,a.points,a.vertices.count,b.points,b.vertices.count,height,&error)
                case .sweep(let id, let radius):
                    guard case .polygon(let path) = sketches[id], path.support == nil, path.openings.isEmpty
                    else { throw CADFailure.message("Elige un perfil libre sin huecos en un plano principal.") }
                    pointer = fx_sweep(path.plane.rawValue,path.points,path.vertices.count,radius,&error)
                case .mate(let fixed, let moving, let axis, let gap):
                    guard fixed != moving else { throw CADFailure.message("Elige dos cuerpos distintos.") }
                    let first = try input(fixed), second = try input(moving)
                    var a = FXMeasure(), b = FXMeasure()
                    guard fx_measure(first,&a,&error) != 0, fx_measure(second,&b,&error) != 0 else { throw failure(&error) }
                    let lowA = SIMD3(a.min.0,a.min.1,a.min.2), highA = SIMD3(a.max.0,a.max.1,a.max.2)
                    let lowB = SIMD3(b.min.0,b.min.1,b.min.2), highB = SIMD3(b.max.0,b.max.1,b.max.2)
                    var shift = (lowA+highA-lowB-highB)/2
                    let i = Int(axis.index)
                    shift[i] = highA[i] - lowB[i] + gap
                    pointer = fx_transform(second,shift.x,shift.y,shift.z,2,0,&error)
                    visible.removeAll { $0 == moving }
                case .revolve(let id, let angle):
                    guard case .polygon(let profile) = sketches[id], !profile.isPath, profile.support == nil
                    else { throw CADFailure.message("Selecciona un perfil libre en un plano principal.") }
                    pointer = fx_revolve(profile.plane.rawValue, profile.points, profile.vertices.count, profile.bores, profile.openings.count, angle, &error)
                case .mirror(let id, let plane, let offset):
                    pointer = fx_mirror(try input(id),plane.rawValue,offset,&error)
                case .drill(let id, let pattern):
                    let base = try input(id)
                    var result: Shape?
                    for center in try pattern.centers() {
                        let hole = withExtendedLifetime(result) { previous in
                            if let outer = pattern.countersink {
                                return fx_countersink(previous?.pointer ?? base,center.x,center.y,pattern.diameter,
                                                      outer,pattern.plane.rawValue,&error)
                            }
                            return fx_hole(previous?.pointer ?? base,center.x,center.y,pattern.diameter,pattern.plane.rawValue,&error)
                        }
                        guard let next = hole
                        else { throw failure(&error) }
                        result = Shape(next)
                    }
                    guard let result else { throw CADFailure.message("Patrón vacío.") }
                    shapes[feature.id] = result
                    visible.removeAll { $0 == id }
                    visible.append(feature.id)
                    continue
                case .hole(let id, let plane, let u, let v, let d):
                    pointer = fx_hole(try input(id), u, v, d, plane.rawValue, &error)
                    visible.removeAll { $0 == id }
                case .detail(let id, let detail, let size):
                    let base = try input(id)
                    if detail.kind == .shell {
                        guard detail.edge == 0 else { throw CADFailure.message("Selecciona una cara para vaciar.") }
                        pointer = fx_shell(base, detail.face, size, &error)
                    } else {
                        pointer = fx_edges(base, detail.face, detail.edge, detail.kind == .chamfer ? 1 : 0, size, &error)
                    }
                    visible.removeAll { $0 == id }
                case .transform(let id, let motion):
                    pointer = fx_transform(try input(id), motion.x, motion.y, motion.z,
                                           motion.axis.index, motion.degrees, &error)
                    if motion.axis == .z || motion.degrees == 0 {
                        if let wheel = motions[id]?.wheel {
                            motions[feature.id] = .gear(try wheel.transformed(motion,about: center(input(id))))
                        } else if case .bearing(let bearing,let origin) = motions[id] {
                            motions[feature.id] = .bearing(bearing,origin+SIMD3(motion.x,motion.y,motion.z))
                        }
                    }
                    if !motion.copy { visible.removeAll { $0 == id } }
                case .cut(let base, let tool), .fuse(let base, let tool), .common(let base, let tool):
                    guard base != tool else { throw CADFailure.message("Selecciona dos cuerpos distintos.") }
                    let a = try input(base), b = try input(tool)
                    switch feature.operation {
                    case .fuse: pointer = fx_fuse(a, b, &error)
                    case .common: pointer = fx_common(a, b, &error)
                    default: pointer = fx_cut(a, b, &error)
                    }
                    visible.removeAll { $0 == base || $0 == tool }
                case .imported(let data):
                    guard data.count <= maxFileSize else { throw CADFailure.message("B-Rep demasiado grande.") }
                    pointer = try withTemporary { folder in
                        let file = folder.appendingPathComponent("base.brep")
                        try data.write(to: file)
                        return fx_import(file.path, 1, &error)
                    }
                }
                guard let pointer else { throw failure(&error) }
                shapes[feature.id] = Shape(pointer)
                visible.append(feature.id)
            } catch {
                throw CADFailure.message("\(feature.title) · \(error.localizedDescription)")
            }
        }
        for id in visible {
            if let driver = motions[id]?.wheel?.driver, !visible.contains(driver) {
                throw CADFailure.message("La rueda motriz cambió de operación. Edita su posición antes del acoplamiento.")
            }
        }
        return (shapes, visible, motions)
    }

    static func bodies(_ project: Project) throws -> [Body] {
        let evaluated = try evaluate(project)
        var finishes: [UUID: Finish] = [:]
        var materials: [UUID: PhysicalMaterial] = [:]
        for feature in project.features {
            let source: UUID?
            switch feature.operation {
            case .polygon(let profile): source = profile.support?.body
            case .transmission(_,let id,_), .joint(_,let id,_), .press(let id, _, _), .mate(_, let id, _, _), .drill(let id, _), .mirror(let id, _, _), .relief(let id, _, _),
                 .detail(let id, _, _), .transform(let id, _), .hole(let id, _, _, _, _), .cut(let id, _),
                 .fuse(let id, _), .common(let id, _): source = id
            default: source = nil
            }
            finishes[feature.id] = feature.finish ?? source.flatMap { finishes[$0] }
            var inherited = source.flatMap { materials[$0] }
            // A union of different materials has no single density, so it needs an explicit one.
            if case .fuse(_, let tool) = feature.operation, materials[tool] != inherited { inherited = nil }
            materials[feature.id] = feature.material ?? inherited
        }
        return try evaluated.visible.map { id in
            guard let shape = evaluated.shapes[id] else { throw CADFailure.message("Cuerpo no disponible.") }
            var error = FXError()
            var bounds = FXMeasure()
            var mesh = FXMesh()
            guard fx_measure(shape.pointer, &bounds, &error) != 0,
                  fx_mesh(shape.pointer, 0.05, &mesh, &error) != 0 else { throw failure(&error) }
            defer { fx_free_mesh(mesh) }
            let low = SIMD3(bounds.min.0, bounds.min.1, bounds.min.2)
            let high = SIMD3(bounds.max.0, bounds.max.1, bounds.max.2)
            let vertices = Array(UnsafeBufferPointer(start: mesh.vertices, count: mesh.count))
            let outlines = Array(UnsafeBufferPointer(start: mesh.lines, count: mesh.lineCount))
            return Body(id: id, vertices: vertices, outlines: outlines, finish: finishes[id] ?? .steel, material: materials[id],
                        minimum: SIMD3<Float>(low), maximum: SIMD3<Float>(high),
                        dimensions: high - low, volume: bounds.volume,
                        centroid: SIMD3(bounds.center.0,bounds.center.1,bounds.center.2), motion: evaluated.motions[id],
                        raceEnds: mesh.innerEnd == 0 ? nil : (mesh.innerEnd,mesh.outerEnd,mesh.innerLineEnd,mesh.outerLineEnd))
        }
    }

    static func importSTEP(_ data: Data) throws -> Data {
        try withTemporary { folder in
            let input = folder.appendingPathComponent("input.step")
            let output = folder.appendingPathComponent("base.brep")
            try data.write(to: input)
            var error = FXError()
            guard let pointer = fx_import(input.path, 0, &error) else { throw failure(&error) }
            let shape = Shape(pointer)
            guard fx_export(shape.pointer, output.path, 2, 0.05, &error) != 0 else { throw failure(&error) }
            return try read(output)
        }
    }

    private static func visibleShape(_ project: Project, body: UUID) throws -> Shape {
        let evaluated = try evaluate(project)
        guard evaluated.visible.contains(body), let shape = evaluated.shapes[body] else {
            throw CADFailure.message("Selecciona un cuerpo visible.")
        }
        return shape
    }

    static func drawing(_ project: Project, body: UUID, sectionY: Double?) throws -> TechnicalDrawing {
        let shape = try visibleShape(project, body: body)
        var bounds = FXMeasure(), error = FXError()
        guard fx_measure(shape.pointer, &bounds, &error) != 0 else { throw failure(&error) }
        var views = [[FXLine]](), circles = [[FXCircle]]()
        for view in 0..<(sectionY == nil ? 3 : 4) {
            var drawing = FXDrawing()
            guard fx_drawing(shape.pointer, Int32(view), sectionY ?? 0, &drawing, &error) != 0 else {
                throw failure(&error)
            }
            defer { fx_free_drawing(&drawing) }
            circles.append(Array(UnsafeBufferPointer(start:drawing.circles,count:drawing.circleCount)))
            views.append(Array(UnsafeBufferPointer(start: drawing.lines, count: drawing.count)))
        }
        return TechnicalDrawing(views: views, circles: circles, bounds: bounds, sectionY: sectionY)
    }

    static func export(_ project: Project, body: UUID, stl: Bool, deflection: Double) throws -> Data {
        let shape = try visibleShape(project, body: body)
        return try withTemporary { folder in
            let file = folder.appendingPathComponent(stl ? "body.stl" : "body.step")
            var error = FXError()
            guard fx_export(shape.pointer, file.path, stl ? 1 : 0, deflection, &error) != 0 else {
                throw failure(&error)
            }
            return try read(file)
        }
    }
}
