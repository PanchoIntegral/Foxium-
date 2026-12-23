import Foundation
import MCP
import Network

let server = Server(name: "foxium", version: "0.1.0")
await server.addTool(
    Tool(name: "echo", description: "Comprueba el transporte stdio de Foxium.",
         inputSchema: ["type": "object", "properties": ["message": ["type": "string"]],
                       "required": ["message"]])
) { arguments, _ in
    .text(arguments["message"]?.stringValue ?? "")
}


let uuid: Value = ["type": "string", "format": "uuid"]
let number: Value = ["type": "number"]
let string: Value = ["type": "string"]
func object(_ fields: [String: Value], required: [String]) -> Value {
    .object(["type": "object", "properties": .object(fields),
             "required": .array(required.map(Value.string)), "additionalProperties": false])
}
func shapeOperation(_ type: String, _ fields: [String: Value], required: [String]) -> Value {
    var fields = fields
    fields["type"] = .object(["const": .string(type)])
    return object(fields, required: ["type"] + required)
}
let selector: Value = ["type": "integer", "minimum": 1]
let operations: Value = [
    "type": "array", "minItems": 1, "maxItems": 15,
    "items": ["oneOf": [
        shapeOperation("create_box", ["widthMm": number, "lengthMm": number, "heightMm": number,
                                       "resultRef": string], required: ["widthMm", "lengthMm", "heightMm"]),
        shapeOperation("create_cylinder", ["radiusMm": number, "heightMm": number, "resultRef": string],
                       required: ["radiusMm", "heightMm"]),
        shapeOperation("create_polygon", ["plane": ["enum": ["XY", "XZ", "YZ"]], "resultRef": string,
            "pointsMm": ["type": "array", "minItems": 3, "maxItems": 128,
                         "items": ["type": "array", "minItems": 2, "maxItems": 2, "items": number]]],
            required: ["plane", "pointsMm"]),
        shapeOperation("create_sketch", ["plane": ["enum": ["XY", "XZ", "YZ"]],
                                        "profile": ["enum": ["rectangle", "circle"]],
                                        "xMm": number, "yMm": number, "widthMm": number, "lengthMm": number,
                                        "radiusMm": number, "resultRef": string],
                       required: ["plane", "profile", "xMm", "yMm"]),
        shapeOperation("extrude", ["target": string, "heightMm": number, "resultRef": string],
                       required: ["target", "heightMm"]),
        shapeOperation("fillet", ["target": string, "radiusMm": number, "faceNumber": selector,
                                  "edgeNumber": selector, "allEdges": ["const": true], "resultRef": string],
                       required: ["target", "radiusMm"]),
        shapeOperation("chamfer", ["target": string, "distanceMm": number, "faceNumber": selector,
                                   "edgeNumber": selector, "allEdges": ["const": true], "resultRef": string],
                       required: ["target", "distanceMm"]),
        shapeOperation("shell", ["target": string, "thicknessMm": number, "faceNumber": selector,
                                 "resultRef": string], required: ["target", "thicknessMm", "faceNumber"]),
        shapeOperation("transform", ["target": string, "dxMm": number, "dyMm": number, "dzMm": number,
                                     "axis": ["enum": ["X", "Y", "Z"]], "degrees": number,
                                     "copy": ["type": "boolean"], "resultRef": string],
                       required: ["target", "dxMm", "dyMm", "dzMm", "axis", "degrees", "copy"]),
        shapeOperation("union", ["target": string, "tool": string, "resultRef": string],
                       required: ["target", "tool"]),
        shapeOperation("intersect", ["target": string, "tool": string, "resultRef": string],
                       required: ["target", "tool"]),
        shapeOperation("subtract", ["target": string, "tool": string, "resultRef": string],
                       required: ["target", "tool"]),
        shapeOperation("through_hole", ["target": string, "xMm": number, "yMm": number, "diameterMm": number,
                                        "axis": ["enum": ["+X", "+Y", "+Z"]], "resultRef": string],
                       required: ["target", "xMm", "yMm", "diameterMm", "axis"]),
        shapeOperation("set_parameter", ["featureId": uuid, "parameter": string, "valueMm": number],
                       required: ["featureId", "parameter", "valueMm"])
    ]]
]
let document = ["documentId": uuid]
let body = ["documentId": uuid, "bodyId": uuid]
let proposal: [String: Value] = ["documentId": uuid, "baseRevision": ["type": "integer"], "requestId": string]
let plan = ["documentId": uuid, "planId": uuid]

func register(_ name: String, _ description: String, _ fields: [String: Value], optional: Bool = false) async {
    await server.addTool(Tool(name: name, description: description,
                              inputSchema: object(fields, required: optional ? [] : fields.keys.sorted()))) { arguments, _ in
        do {
            let data = try await callApp(name, arguments)
            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let error = json["error"] as? String {
                return CallTool.Result(content: [.text(error)], isError: true)
            }
            return .text(String(decoding: data, as: UTF8.self))
        } catch {
            return CallTool.Result(content: [.text("FOXIUM_UNAVAILABLE: \(error.localizedDescription)")], isError: true)
        }
    }
}
await register("get_document_summary", "Resume el documento autorizado y proporciona su ID y revisión.", document, optional: true)
await register("list_features", "Lista las operaciones y sus parámetros en milímetros.", document)
await register("get_measurements", "Devuelve dimensiones y volumen calculados por OCCT.", body)
await register("validate_geometry", "Devuelve la validación del cuerpo calculada por el motor.", body)
await register("propose_design", "Previsualiza un lote del CAD en milímetros. Pide las dimensiones esenciales que falten. create_polygon cierra los pares [U,V] sin repetir el primero. Transform gira sobre el centro de la envolvente antes de desplazar. copy conserva el original. Para fillet/chamfer elige solo edgeNumber, faceNumber o allEdges=true. Para shell, faceNumber indica la abertura. Usa la selección de get_document_summary y pide que seleccionen si falta. La aprobación ocurre en Foxium.",
               proposal.merging(["operations": operations]) { _, new in new })
await register("analyze_printability", "Comprueba el cierre de la malla visual y la envolvente X, Y y Z en la orientación actual.",
               body.merging(["buildVolumeMm": ["type": "array", "items": number, "minItems": 3, "maxItems": 3]]) { _, new in new })
await register("get_plan_status", "Consulta el estado de la propuesta.", plan)
await register("discard_plan", "Descarta una propuesta pendiente.", plan)
await register("propose_export", "Solicita exportar un cuerpo. La ruta y su aprobación se eligen en Foxium.",
               proposal.merging(["bodyId": uuid, "format": ["enum": ["step", "stl"]]]) { _, new in new })

try await server.start(transport: StdioTransport())
try await server.waitUntilFinished()

enum IPCFailure: Error { case unpaired, IO }

func callApp(_ tool: String, _ arguments: [String: Value]) async throws -> Data {
    let env = ProcessInfo.processInfo.environment
    guard let path = env["FOXIUM_SOCKET"], let token = env["FOXIUM_TOKEN"] else { throw IPCFailure.unpaired }
    var message = arguments
    message["token"] = .string(token)
    message["tool"] = .string(tool)
    let data = try JSONEncoder().encode(message)
    guard data.count < 32768 else { throw IPCFailure.IO }

    let connection = NWConnection(to: .unix(path: path), using: NWParameters(tls: nil, tcp: NWProtocolTCP.Options()))
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
            let queue = DispatchQueue(label: "com.foxium.mcp.call")
            let call = IPCExchange(connection: connection, continuation: continuation)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: data + Data([10]), completion: .contentProcessed { error in
                        if let error { call.finish(.failure(error)) }
                        else { call.read() }
                    })
                case .failed(let error), .waiting(let error): call.finish(.failure(error))
                case .cancelled: call.finish(.failure(IPCFailure.IO))
                default: break
                }
            }
            queue.asyncAfter(deadline: .now() + 120) { [weak call] in call?.finish(.failure(IPCFailure.IO)) }
            connection.start(queue: queue)
        }
    } onCancel: { connection.cancel() }
}

final class IPCExchange: @unchecked Sendable {
    let connection: NWConnection
    var continuation: CheckedContinuation<Data, Error>?
    var reply = Data()

    init(connection: NWConnection, continuation: CheckedContinuation<Data, Error>) {
        self.connection = connection
        self.continuation = continuation
    }

    // Access is serialized by the queue passed to NWConnection.start.
    func finish(_ result: Result<Data, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        connection.stateUpdateHandler = nil
        connection.cancel()
        continuation.resume(with: result)
    }

    func read() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { bytes, _, complete, error in
            if let error { self.finish(.failure(error)); return }
            self.reply.append(bytes ?? Data())
            if self.reply.count > 65536 { self.finish(.failure(IPCFailure.IO)); return }
            if let end = self.reply.firstIndex(of: 10) { self.finish(.success(Data(self.reply[..<end]))) }
            else if complete { self.finish(.failure(IPCFailure.IO)) }
            else { self.read() }
        }
    }
}
