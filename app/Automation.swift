import Foundation
import Network

struct AgentOperation: Codable, Equatable {
    let type: String
    let plane: String?
    let profile: String?
    let pointsMm: [[Double]]?
    let tool: String?
    let resultRef: String?
    let target: String?
    let featureId: UUID?
    let widthMm: Double?
    let lengthMm: Double?
    let heightMm: Double?
    let radiusMm: Double?
    let diameterMm: Double?
    let faceNumber: UInt32?
    let edgeNumber: UInt32?
    let distanceMm: Double?
    let thicknessMm: Double?
    let allEdges: Bool?
    let dxMm: Double?
    let dyMm: Double?
    let dzMm: Double?
    let degrees: Double?
    let copy: Bool?
    let xMm: Double?
    let yMm: Double?
    let axis: String?
    let parameter: String?
    let valueMm: Double?
}

struct AgentRequest: Codable {
    let token: String
    let tool: String
    let documentId: UUID?
    let bodyId: UUID?
    let baseRevision: Int?
    let requestId: String?
    let planId: UUID?
    let operations: [AgentOperation]?
    let format: String?
    let buildVolumeMm: [Double]?
}

struct AgentReply: Codable {
    var error: String?
    var documentId: UUID?
    var revision: Int?
    var units: String?
    var bodyIds: [UUID]?
    var features: [AgentFeature]?
    var selectedBodyId: UUID?
    var faceNumber: UInt32?
    var edgeNumber: UInt32?
    var measurements: [AgentMeasurement]?
    var warnings: [String]?
    var meshClosed: Bool?
    var fitsBuildVolume: Bool?
    var planId: UUID?
    var status: String?
}

struct AgentFeature: Codable {
    let id: UUID
    let title: String
    let parameters: [String: Double]
}

struct AgentMeasurement: Codable {
    let bodyId: UUID
    let dimensionsMm: [Double]
    let volumeMm3: Double
    let valid: Bool

    init(_ body: Body) {
        bodyId = body.id
        dimensionsMm = [body.dimensions.x, body.dimensions.y, body.dimensions.z]
        volumeMm3 = body.volume
        valid = true
    }

    enum CodingKeys: String, CodingKey { case bodyId, dimensionsMm, volumeMm3, valid }
}

extension DetailKind {
    var parameterName: String {
        switch self {
        case .fillet: "radius"
        case .chamfer: "distance"
        case .shell: "thickness"
        }
    }
}

extension Feature {
    var agentView: AgentFeature {
        let parameters: [String: Double]
        switch operation {
        case .box(let x, let y, let z): parameters = ["width": x, "length": y, "height": z]
        case .cylinder(let r, let h): parameters = ["radius": r, "height": h]
        case .hole(_, _, let u, let v, let d): parameters = ["x": u, "y": v, "diameter": d]
        case .sketch(_, let circle, let u, let v, let w, let l):
            parameters = circle ? ["u": u, "v": v, "radius": w] : ["u": u, "v": v, "width": w, "length": l]
        case .ellipse(_, let u, let v, let a, let b):
            parameters = ["u": u, "v": v, "radiusU": a, "radiusV": b]
        case .polygon(let profile):
            parameters = ["vertices": Double(profile.vertices.count)]
        case .drill(_, let d): parameters = ["diameter": d.diameter, "columns": Double(d.columns), "rows": Double(d.rows)]
        case .mirror(_, _, let offset): parameters = ["offset": offset]
        case .relief(_, let depth, _): parameters = ["depth": depth]
        case .revolve(_, let angle): parameters = ["degrees": angle]
        case .press(_,let face,let distance): parameters = ["faceNumber": Double(face),"distance": distance]
        case .bend(let b):
            var values = ["legA":b.a, "legB":b.b, "width":b.width, "thickness":b.thickness, "radius":b.radius, "k":b.k, "degrees":b.degrees]
            if b.down == true { values["down"] = 1 }
            if let c = b.second {
                values.merge(["legC":c.length, "radius2":c.radius, "k2":c.k, "degrees2":c.degrees, "down2":c.down ? 1 : 0]) { $1 }
            }
            parameters = values
        case .bearing(let b): parameters = ["bore": b.bore, "outer": b.outer, "width": b.width, "ball": b.ball, "count": Double(b.count)]
        case .transmission(_,_,let angle): parameters = ["angle": angle]
        case .gear(let g): parameters = ["teeth": Double(g.teeth), "module": g.module, "thickness": g.thickness, "bore": g.bore]
        case .joint(_,_,let j): parameters = ["position": j.position, "lower": j.lower, "upper": j.upper, "axis": Double(j.axis.index)]
        case .hardware(let part, let size, let length):
            parameters = ["diameter": Double(size.rawValue), "length": part.variableLength ? length :
                          (part == .nut ? size.dimensions.nut : size.dimensions.thickness)]
        case .loft(_, _, let h): parameters = ["height": h]
        case .sweep(_, let r): parameters = ["radius": r]
        case .mate(_, _, _, let gap): parameters = ["gap": gap]
        case .twoSided(_, let h, let r): parameters = ["height": h, "reverse": r]
        case .extrude(_, let h): parameters = ["height": h]
        case .detail(_, let detail, let size):
            var values = [detail.kind.parameterName: size]
            if detail.face > 0 { values["faceNumber"] = Double(detail.face) }
            if detail.edge > 0 { values["edgeNumber"] = Double(detail.edge) }
            if detail.face == 0 && detail.edge == 0 { values["allEdges"] = 1 }
            parameters = values
        case .transform(_, let motion):
            parameters = ["dx": motion.x, "dy": motion.y, "dz": motion.z, "degrees" + motion.axis.rawValue: motion.degrees]
        case .cut, .fuse, .common, .imported: parameters = [:]
        }
        return AgentFeature(id: id, title: title, parameters: parameters)
    }
}

@MainActor
final class AgentSession {
    struct Plan {
        let id: UUID
        let requestId: String
        let revision: Int
        let operations: [AgentOperation]
        let tool: String
        let bodyId: UUID?
        let format: String?
        let expires: Date
        var status: String
    }

    let token = UUID().uuidString + UUID().uuidString
    let document: UUID
    let folder: URL
    var path: String { folder.appendingPathComponent("cad.sock").path }
    private let listener: NWListener
    var calls = 0
    let expires: Date
    var plans: [UUID: Plan] = [:]

    init(document: UUID, expires: Date, handler: @escaping @MainActor (AgentRequest) async -> AgentReply) throws {
        self.document = document
        self.expires = expires
        folder = URL(fileURLWithPath: "/tmp/foxium-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let parameters = NWParameters(tls: nil, tcp: NWProtocolTCP.Options())
        parameters.requiredLocalEndpoint = .unix(path: folder.appendingPathComponent("cad.sock").path)
        do {
            listener = try NWListener(using: parameters)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        let queue = DispatchQueue(label: "com.foxium.ipc")
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 125) { connection.cancel() }
            Self.receive(connection, data: Data(), handler: handler)
        }
        listener.start(queue: queue)
    }

    func stop() {
        listener.cancel()
        try? FileManager.default.removeItem(at: folder)
    }

    private nonisolated static func receive(
        _ connection: NWConnection, data: Data,
        handler: @escaping @MainActor (AgentRequest) async -> AgentReply
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 32768) { chunk, _, complete, error in
            let bytes = data + (chunk ?? Data())
            guard error == nil, bytes.count <= 32768 else { connection.cancel(); return }
            guard let newline = bytes.firstIndex(of: 10) else {
                if complete { connection.cancel() } else { receive(connection, data: bytes, handler: handler) }
                return
            }
            guard let request = try? JSONDecoder().decode(AgentRequest.self, from: bytes[..<newline]) else {
                connection.cancel()
                return
            }
            Task {
                let reply = await handler(request)
                let data = (try? JSONEncoder().encode(reply)) ?? Data()
                connection.send(content: data + Data([10]), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }
}

extension Project {
    func applying(_ operations: [AgentOperation]) throws -> Project {
        var result = self
        var aliases: [String: UUID] = [:]
        let invalid = CADFailure.message("Operación, parámetros o referencia no válidos.")
        for item in operations {
            let operation: Operation
            switch item.type {
            case "create_box":
                guard let w = item.widthMm, let l = item.lengthMm, let h = item.heightMm else { throw invalid }
                operation = .box(w, l, h)
            case "create_cylinder":
                guard let r = item.radiusMm, let h = item.heightMm else { throw invalid }
                operation = .cylinder(r, h)
            case "create_sketch", "create_polygon":
                let plane: Plane
                switch item.plane {
                case "XY": plane = .xy
                case "XZ": plane = .xz
                case "YZ": plane = .yz
                default: throw invalid
                }
                if item.type == "create_polygon" {
                    guard let points = item.pointsMm, (3...128).contains(points.count),
                          points.allSatisfy({ $0.count == 2 }) else { throw invalid }
                    let vertices = points.map { SketchVertex(position: SIMD2($0[0], $0[1])) }
                    operation = .polygon(PolygonSketch(plane: plane, vertices: vertices))
                    break
                }
                guard let u = item.xMm, let v = item.yMm else { throw invalid }
                if item.profile == "circle", let r = item.radiusMm {
                    operation = .sketch(plane, true, u, v, r, 0)
                } else if item.profile == "rectangle", let w = item.widthMm, let l = item.lengthMm {
                    operation = .sketch(plane, false, u, v, w, l)
                } else { throw invalid }
            case "extrude":
                guard let target = item.target, let id = aliases[target] ?? UUID(uuidString: target),
                      let height = item.heightMm else { throw invalid }
                operation = .extrude(id, height)
            case "fillet", "chamfer", "shell":
                guard let kind = DetailKind(rawValue: item.type),
                      let target = item.target, let id = aliases[target] ?? UUID(uuidString: target),
                      item.faceNumber != 0, item.edgeNumber != 0 else { throw invalid }
                let face = item.faceNumber ?? 0, edge = item.edgeNumber ?? 0
                let scopes = [face > 0, edge > 0, item.allEdges == true]
                guard scopes.filter({ $0 }).count == 1, kind != .shell || face > 0 else { throw invalid }
                let size = kind == .shell ? item.thicknessMm : kind == .fillet ? item.radiusMm : item.distanceMm
                guard let size else { throw invalid }
                operation = .detail(id, Detail(kind: kind, face: face, edge: edge), size)
            case "transform":
                guard let target = item.target, let id = aliases[target] ?? UUID(uuidString: target),
                      let x = item.dxMm, let y = item.dyMm, let z = item.dzMm,
                      let axis = RotationAxis(rawValue: item.axis ?? ""),
                      let degrees = item.degrees, let copy = item.copy else { throw invalid }
                operation = .transform(id, Placement(x: x, y: y, z: z, axis: axis, degrees: degrees, copy: copy))
            case "subtract", "union", "intersect":
                guard let target = item.target, let id = aliases[target] ?? UUID(uuidString: target),
                      let tool = item.tool, let toolId = aliases[tool] ?? UUID(uuidString: tool) else { throw invalid }
                switch item.type {
                case "union": operation = .fuse(id, toolId)
                case "intersect": operation = .common(id, toolId)
                default: operation = .cut(id, toolId)
                }
            case "through_hole":
                guard let target = item.target, let id = aliases[target] ?? UUID(uuidString: target),
                      let x = item.xMm, let y = item.yMm, let d = item.diameterMm else { throw invalid }
                let plane: Plane
                switch item.axis {
                case "+Z": plane = .xy
                case "+Y": plane = .xz
                case "+X": plane = .yz
                default: throw invalid
                }
                operation = .hole(id, plane, x, y, d)
            case "set_parameter":
                guard let id = item.featureId, let value = item.valueMm,
                      let index = result.features.firstIndex(where: { $0.id == id }) else { throw invalid }
                let original = result.features[index].operation
                switch (original, item.parameter) {
                case (.box(_, let y, let z), "width"): operation = .box(value, y, z)
                case (.box(let x, _, let z), "length"): operation = .box(x, value, z)
                case (.box(let x, let y, _), "height"): operation = .box(x, y, value)
                case (.cylinder(_, let h), "radius"): operation = .cylinder(value, h)
                case (.cylinder(let r, _), "height"): operation = .cylinder(r, value)
                case (.detail(let target, let detail, _), let name):
                    guard name == detail.kind.parameterName else { throw invalid }
                    operation = .detail(target, detail, value)
                case (.extrude(let sketch, _), "height"): operation = .extrude(sketch, value)
                case (.hole(let target, let plane, let u, let v, _), "diameter"):
                    operation = .hole(target, plane, u, v, value)
                default: throw invalid
                }
                result.features[index].operation = operation
                continue
            default: throw invalid
            }
            let feature = Feature(operation: operation)
            if let alias = item.resultRef {
                guard !alias.isEmpty, alias.count <= 64, aliases[alias] == nil,
                      UUID(uuidString: alias) == nil else { throw invalid }
                aliases[alias] = feature.id
            }
            result.features.append(feature)
        }
        return result
    }
}
