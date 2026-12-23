import FoxiumEngine
import SwiftUI
import simd

/// Sole owner of an engine surface. The pointer stays private: Swift sees FXShape and FXSurface as the same type.
final class Surface {
    private let pointer: OpaquePointer
    /// Relative to the net: a fixed 0.05 mm takes minutes on a steep 16 × 16 net and blocks Kernel.queue.
    private let deflection: Double

    /// Control points by rows.
    init(_ points: [FXVector], rows: Int, columns: Int) throws {
        guard (2...16).contains(rows), (2...16).contains(columns) else {
            throw CADFailure.message("La red debe tener entre 2 y 16 puntos por lado.")
        }
        guard points.count == rows*columns else { throw CADFailure.message("La red de control está incompleta.") }
        var error = FXError()
        guard let pointer = fx_surface(points,rows,columns,&error) else { throw Self.failure(error) }
        self.pointer = pointer
        let positions = points.map { SIMD3($0.x,$0.y,$0.z) }
        let low = positions.reduce(positions[0],simd_min), high = positions.reduce(positions[0],simd_max)
        deflection = max(0.001,length(high-low)/1000)
    }
    deinit { fx_free_surface(pointer) }

    private static func failure(_ error: FXError) -> CADFailure {
        withUnsafeBytes(of: error.message) { .message(String(decoding: $0.prefix { $0 != 0 },as: UTF8.self)) }
    }

    /// Drawable only by the viewport: an open mesh without volume or material that never joins a project.
    func preview() throws -> Body {
        var mesh = FXMesh(), error = FXError()
        guard fx_surface_mesh(pointer,deflection,&mesh,&error) != 0 else { throw Self.failure(error) }
        defer { fx_free_mesh(mesh) }
        let vertices = Array(UnsafeBufferPointer(start: mesh.vertices,count: mesh.count))
        let positions = vertices.map { SIMD3($0.x,$0.y,$0.z) }
        let low = positions.reduce(positions[0],simd_min), high = positions.reduce(positions[0],simd_max)
        return Body(id: UUID(),vertices: vertices,
                    outlines: Array(UnsafeBufferPointer(start: mesh.lines,count: mesh.lineCount)),
                    finish: .jade,material: nil,minimum: low,maximum: high,
                    dimensions: SIMD3<Double>(high-low),volume: 0,centroid: SIMD3<Double>(low+high)/2)
    }
}

/// Inside a View, `Body` means its own associated type.
private typealias SurfaceBody = Body

/// Unlike MotionViewport, reloads the mesh on each change and keeps the camera.
private struct SurfaceViewport: NSViewRepresentable {
    let surface: Body?
    let camera: String
    let action: Int

    func makeNSView(context: Context) -> MetalViewport {
        let view = MetalViewport()
        view.setAccessibilityLabel("Vista previa de la superficie")
        view.changeView = { [weak view] preset in
            if preset != "Libre" { view?.orient(preset) }
        }
        return view
    }

    func updateNSView(_ view: MetalViewport, context: Context) {
        if let surface { view.load([surface]) }
        if view.cameraAction != action {
            view.cameraAction = action
            view.orient(camera)
        }
        view.redraw()
    }
}

struct SurfacePreview: View {
    private static let spacing = 20.0
    @Environment(\.closeSheet) private var dismiss
    @State private var rows = 4
    @State private var columns = 4
    @State private var heights = Array(repeating: Array(repeating: 0.0,count: 16),count: 16)
    @State private var surface: SurfaceBody?
    @State private var issue: String?
    @State private var camera = "Isométrica"
    @State private var action = 1
    private var net: [[Double]] { heights.prefix(rows).map { Array($0.prefix(columns)) } }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Label("Superficie NURBS",systemImage: "square.grid.3x3").font(.headline)
                Spacer()
                CameraMenu(camera: $camera,action: $action)
                Button("Cerrar") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            SurfaceViewport(surface: surface,camera: camera,action: action)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            HStack {
                Stepper("Filas (Y): \(rows)",value: $rows,in: 2...16)
                Stepper("Columnas (X): \(columns)",value: $columns,in: 2...16)
                Spacer()
                Text("Alturas Z en mm · \(Self.spacing.formatted()) mm entre puntos").foregroundStyle(.secondary)
            }
            ScrollView([.horizontal,.vertical]) {
                Grid(horizontalSpacing: 6,verticalSpacing: 6) {
                    ForEach(0..<rows,id: \.self) { row in
                        GridRow {
                            ForEach(0..<columns,id: \.self) { column in
                                TextField("Altura",value: $heights[row][column],format: .number)
                                    .labelsHidden().frame(width: 64)
                                    .accessibilityLabel("Altura, fila \(row+1), columna \(column+1)")
                            }
                        }
                    }
                }.padding(2)
            }.frame(height: 125)
            Text(issue ?? "Superficie abierta, solo de vista previa. No tiene volumen ni masa y no se añade al documento.")
                .font(.caption).foregroundStyle(issue == nil ? Color.secondary : Color.red)
        }.padding(18).frame(minWidth: 710,idealWidth: 890,minHeight: 540,idealHeight: 680)
        .task(id: net) { await update(net) }
    }

    private func update(_ net: [[Double]]) async {
        let points = net.enumerated().flatMap { row,line in
            line.enumerated().map { FXVector(x: Double($0)*Self.spacing,y: Double(row)*Self.spacing,z: $1) }
        }
        let result: Result<SurfaceBody,Error> = await withCheckedContinuation { continuation in
            Kernel.queue.async {
                continuation.resume(returning: Result {
                    try Surface(points,rows: net.count,columns: net[0].count).preview()
                })
            }
        }
        guard !Task.isCancelled else { return }
        do {
            surface = try result.get()
            issue = nil
        } catch { issue = error.localizedDescription }
    }
}
