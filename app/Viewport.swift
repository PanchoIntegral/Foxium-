import AppKit
import FoxiumEngine
import MetalKit
import SwiftUI
import simd

enum FaceAction: String, CaseIterable {
    case press = "Extruir cara…", sketch = "Boceto en esta cara…", round = "Redondear contorno…", shell = "Vaciar por esta cara…"
    case move = "Mover y girar…", copy = "Duplicar…"
}

struct Viewport: NSViewRepresentable {
    let bodies: [Body]
    let revision: Int
    let showAxes: Bool
    let onTranslate: (UUID, SIMD3<Double>) -> Void
    let onPress: (UUID, UInt32, Double) -> Void
    let onContext: (UUID, UInt32, FaceAction) -> Void
    let selected: Set<UUID>
    let showEdges: Bool
    let showDimensions: Bool
    let changeView: (String) -> Void
    let face: UInt32?
    let edge: UInt32?
    let camera: String
    let cameraAction: Int
    let showGrid: Bool
    let pick: (UUID?, UInt32?, UInt32?, Bool) -> Void

    func makeNSView(context: Context) -> MetalViewport {
        MetalViewport()
    }

    func updateNSView(_ view: MetalViewport, context: Context) {
        view.pick = pick
        view.onTranslate = onTranslate
        view.overlay.showAxes = showAxes
        if !showAxes || view.selected != selected || view.revision != revision { view.cancelTranslation() }
        view.onPress = onPress
        view.onContext = onContext
        view.changeView = changeView
        view.showEdges = showEdges
        view.overlay.showDimensions = showDimensions
        if view.revision != revision {
            view.revision = revision
            view.load(bodies)
        }
        if view.cameraAction != cameraAction {
            view.cameraAction = cameraAction
            view.orient(camera)
        }
        view.showGrid = showGrid
        view.selected = selected
        view.face = face
        view.edge = edge
        let count = bodies.count == 1 ? "1 cuerpo" : "\(bodies.count) cuerpos"
        view.setAccessibilityValue("\(camera) · \(count)")
        view.redraw()
    }
}

private struct CloseSheet: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    /// SwiftUI's `dismiss` does not reach a `metalSheet`.
    var closeSheet: () -> Void {
        get { self[CloseSheet.self] }
        set { self[CloseSheet.self] = newValue }
    }
}

extension View {
    /// Use instead of `sheet` for content with a MetalViewport: on macOS 27.2 SwiftUI sheets never composite Metal layers.
    func metalSheet<Content: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> Content) -> some View {
        background(SheetAnchor(isPresented: isPresented, content: content))
    }
}

private struct SheetAnchor<Content: View>: NSViewControllerRepresentable {
    final class Sheet: NSHostingController<AnyView> {
        var closed: () -> Void = {}
        override func viewDidDisappear() {
            super.viewDidDisappear()
            closed()
        }
    }

    @Binding var isPresented: Bool
    let content: () -> Content

    func makeNSViewController(context: Context) -> NSViewController {
        let anchor = NSViewController()
        anchor.view = NSView()
        return anchor
    }

    func updateNSViewController(_ anchor: NSViewController, context: Context) {
        // Presenting during a SwiftUI update crashes AppKit's display cycle.
        DispatchQueue.main.async {
            let open = anchor.presentedViewControllers?.first
            if isPresented, open == nil, anchor.view.window != nil {
                let sheet = Sheet(rootView: AnyView(content().environment(\.closeSheet) { isPresented = false }))
                sheet.closed = { isPresented = false }
                anchor.presentAsSheet(sheet)
            } else if !isPresented, let open { anchor.dismiss(open) }
        }
    }
}

final class MetalViewport: MTKView, MTKViewDelegate {
    private struct Batch {
        let body: Body
        let buffer: MTLBuffer
        let lines: MTLBuffer?
    }

    var playback: Playback?
    /// Presentation-only displacement by body, never written to the document.
    var offsets: [UUID: SIMD3<Float>] = [:] {
        didSet { if offsets != oldValue { frameBodies() } }
    }
    private var batches: [Batch] = []
    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var depth: MTLDepthStencilState?
    private var center = SIMD3<Float>.zero
    private var radius: Float = 10
    private var zoom: Float = 1
    private var pan = SIMD2<Float>.zero
    private var azimuth: Float = .pi / 4
    private var elevation: Float = 0.62
    private var dragged = false
    var canRender: Bool { queue != nil && pipeline != nil && depth != nil }
    var showGrid = true
    var revision = -1
    var cameraAction = -1
    var selected = Set<UUID>()
    var showEdges = true
    var changeView: ((String) -> Void)?
    private var hover: (UUID, UInt32, UInt32?)?
    private var tracking: NSTrackingArea?
    let overlay = ViewportOverlay()
    var face: UInt32?
    var edge: UInt32?
    var pick: ((UUID?, UInt32?, UInt32?, Bool) -> Void)?

    init() {
        super.init(frame: .zero, device: MTLCreateSystemDefaultDevice())
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Modelo 3D")
        setAccessibilityHelp("Usa Historial para seleccionar una operación y Vista para cambiar la orientación.")
        isPaused = true
        enableSetNeedsDisplay = true
        depthStencilPixelFormat = .depth32Float
        clearColor = MTLClearColor(red: 0.075, green: 0.091, blue: 0.12, alpha: 1)
        if let device {
            queue = device.makeCommandQueue()
            let depthDescriptor = MTLDepthStencilDescriptor()
            depthDescriptor.depthCompareFunction = .less
            depthDescriptor.isDepthWriteEnabled = true
            depth = device.makeDepthStencilState(descriptor: depthDescriptor)
            do {
                let library = try device.makeLibrary(source: Self.shader, options: nil)
                let descriptor = MTLRenderPipelineDescriptor()
                descriptor.vertexFunction = library.makeFunction(name: "projectVertex")
                descriptor.fragmentFunction = library.makeFunction(name: "shadeFragment")
                descriptor.colorAttachments[0].pixelFormat = colorPixelFormat
                descriptor.depthAttachmentPixelFormat = depthStencilPixelFormat
                pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
            } catch {
                NSLog("Foxium Metal: %@", error.localizedDescription)
            }
        }
        delegate = self
        overlay.wantsLayer = true
        overlay.frame = bounds
        overlay.autoresizingMask = [.width, .height]
        addSubview(overlay)
    }

    required init(coder: NSCoder) { fatalError("Use init()") }

    func load(_ bodies: [Body]) {
        let wasEmpty = batches.isEmpty
        batches = bodies.compactMap { body in
            let buffer = body.vertices.withUnsafeBytes { bytes in
                bytes.baseAddress.flatMap { device?.makeBuffer(bytes: $0, length: bytes.count) }
            }
            let lines = body.outlines.withUnsafeBytes { bytes in
                bytes.isEmpty ? nil : bytes.baseAddress.flatMap { device?.makeBuffer(bytes: $0, length: bytes.count) }
            }
            return buffer.map { Batch(body: body, buffer: $0, lines: lines) }
        }
        hover = nil
        if wasEmpty || batches.contains(where: { length(($0.body.minimum + $0.body.maximum) / 2 - center) > radius }) { fit() }
    }

    private func offset(_ body: Body) -> SIMD3<Float> { offsets[body.id] ?? .zero }

    private func frameBodies() {
        guard let first = batches.first?.body else { return }
        let low = batches.reduce(first.minimum + offset(first)) { simd_min($0, $1.body.minimum + offset($1.body)) }
        let high = batches.reduce(first.maximum + offset(first)) { simd_max($0, $1.body.maximum + offset($1.body)) }
        center = (low + high) / 2
        radius = max(length(high - low) / 2, 0.01)
    }

    private func fit() {
        guard !batches.isEmpty else { return }
        frameBodies()
        zoom = 1
        pan = .zero
    }

    func orient(_ preset: String) {
        switch preset {
        case "Ajustar": fit()
        case "Superior": azimuth = -.pi / 2; elevation = .pi / 2
        case "Frontal": azimuth = -.pi / 2; elevation = 0
        case "Inferior": azimuth = -.pi / 2; elevation = -.pi / 2
        case "Posterior": azimuth = .pi / 2; elevation = 0
        case "Izquierda": azimuth = .pi; elevation = 0
        case "Libre": return
        case "Lateral": azimuth = 0; elevation = 0
        default: azimuth = .pi / 4; elevation = 0.62
        }
        redraw()
    }

    func redraw() {
        needsDisplay = true
        overlay.right = basis.right
        overlay.up = basis.up
        overlay.center = center
        overlay.pan = pan
        overlay.scale = scale
        overlay.body = selected.count == 1 ? batches.first { selected.contains($0.body.id) }?.body : nil
        overlay.needsDisplay = true
    }

    private var basis: (right: SIMD3<Float>, up: SIMD3<Float>, eye: SIMD3<Float>) {
        let r = SIMD3(-sin(azimuth), cos(azimuth), 0)
        let e = SIMD3(cos(azimuth) * cos(elevation), sin(azimuth) * cos(elevation), sin(elevation))
        return (r, cross(e, r), e)
    }

    private var scale: SIMD2<Float> {
        let aspect = Float(max(1, bounds.width) / max(1, bounds.height))
        let extent = zoom / (radius * 1.18)
        return SIMD2(extent / max(aspect, 1), extent * min(aspect, 1))
    }

    private func gridVertices() -> [FXVertex] {
        let span = radius / zoom
        let step = Float(SketchGrid.readableStep(for: Double(span) / 6))
        let gridX = (center.x / step).rounded() * step
        let gridY = (center.y / step).rounded() * step
        let extent = step * 12
        let x0 = gridX - extent, x1 = gridX + extent
        let y0 = gridY - extent, y1 = gridY + extent
        var vertices: [FXVertex] = []
        func line(_ start: SIMD3<Float>, _ end: SIMD3<Float>, color: UInt32) {
            vertices.append(FXVertex(x: start.x, y: start.y, z: start.z, face: color))
            vertices.append(FXVertex(x: end.x, y: end.y, z: end.z, face: color))
        }
        for number in -12...12 {
            let x = gridX + Float(number) * step
            let y = gridY + Float(number) * step
            line(SIMD3(x, y0, 0), SIMD3(x, y1, 0), color: x == 0 ? 2 : 0)
            line(SIMD3(x0, y, 0), SIMD3(x1, y, 0), color: y == 0 ? 1 : 0)
        }
        line(.zero, SIMD3(0, 0, step * 3), color: 3)
        return vertices
    }

    func draw(in view: MTKView) {
        guard let descriptor = currentRenderPassDescriptor, let drawable = currentDrawable,
              let pipeline, let command = queue?.makeCommandBuffer(),
              let encoder = command.makeRenderCommandEncoder(descriptor: descriptor) else { return }
        encoder.setRenderPipelineState(pipeline)
        let (r, u, e) = basis
        let s = scale
        let z = -e / (radius * 6)
        let rowX = SIMD4(r * s.x, pan.x - dot(r, center) * s.x)
        let rowY = SIMD4(u * s.y, pan.y - dot(u, center) * s.y)
        let rowZ = SIMD4(z, 0.5 - dot(z, center))
        var matrix = simd_float4x4(rows: [rowX, rowY, rowZ, SIMD4(0, 0, 0, 1)])
        encoder.setVertexBytes(&matrix, length: MemoryLayout<simd_float4x4>.stride, index: 1)
        let turns = playback?.position(at: ProcessInfo.processInfo.systemUptime)
        var identity = matrix_identity_float4x4
        encoder.setVertexBytes(&identity,length: MemoryLayout<simd_float4x4>.stride,index: 3)
        var neutral = SIMD3<Float>.zero
        var none = UInt32.max
        encoder.setFragmentBytes(&neutral, length: MemoryLayout<SIMD3<Float>>.stride, index: 0)
        encoder.setFragmentBytes(&none, length: 4, index: 1)
        if showGrid {
            let vertices = gridVertices()
            var grid = UInt32.max - 2
            encoder.setVertexBytes(&grid, length: MemoryLayout<UInt32>.size, index: 2)
            vertices.withUnsafeBytes { bytes in
                if let address = bytes.baseAddress {
                    encoder.setVertexBytes(address, length: bytes.count, index: 0)
                    encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: vertices.count)
                }
            }
        }
        func drawBatch(_ body: Body, _ type: MTLPrimitiveType, _ count: Int) {
            var start = 0
            if let turns {
                func section(_ end: Int, _ transform: simd_float4x4) {
                    guard end > start else { return }
                    var pose = transform
                    encoder.setVertexBytes(&pose,length: MemoryLayout<simd_float4x4>.stride,index: 3)
                    encoder.drawPrimitives(type:type,vertexStart:start,vertexCount:end-start)
                    start = end
                }
                if case .bearing = body.motion, let ends = body.raceEnds, let motion = body.motion {
                    section(type == .triangle ? ends.inner : ends.innerLine,motion.matrix(turns:turns,innerRace:true))
                    section(type == .triangle ? ends.outer : ends.outerLine,matrix_identity_float4x4)
                }
                section(count,body.motion?.matrix(turns: turns) ?? matrix_identity_float4x4)
                return
            }
            var pose = matrix_identity_float4x4
            pose.columns.3 = SIMD4(offset(body),1)
            encoder.setVertexBytes(&pose,length: MemoryLayout<simd_float4x4>.stride,index: 3)
            if let drag = axisDrag {
                var model = matrix
                if drag.id == body.id { model.columns.3 = matrix * SIMD4(overlay.translation,1) }
                encoder.setVertexBytes(&model,length: MemoryLayout<simd_float4x4>.stride,index: 1)
            }
            encoder.drawPrimitives(type:type,vertexStart:0,vertexCount:count)
        }
        encoder.setDepthStencilState(depth)
        for batch in batches {
            let chosen = selected.contains(batch.body.id)
            var highlight = chosen ? (face ?? (UInt32.max - 1)) : UInt32.max
            var hovered = hover.flatMap { $0.0 == batch.body.id ? $0.1 : nil } ?? UInt32.max
            var tint = batch.body.finish.color
            encoder.setFragmentBytes(&tint, length: MemoryLayout<SIMD3<Float>>.stride, index: 0)
            encoder.setFragmentBytes(&hovered, length: 4, index: 1)
            encoder.setVertexBuffer(batch.buffer, offset: 0, index: 0)
            encoder.setVertexBytes(&highlight, length: MemoryLayout<UInt32>.size, index: 2)
            drawBatch(batch.body,.triangle,batch.body.vertices.count)
        }
        if showEdges || edge != nil {
            var outline = UInt32.max - 3
            encoder.setDepthBias(-1, slopeScale: -1, clamp: -0.0001)
            encoder.setVertexBytes(&outline, length: 4, index: 2)
            for batch in batches {
                guard let lines = batch.lines else { continue }
                var marked = selected.contains(batch.body.id) ? edge ?? 0 : 0
                if hover?.0 == batch.body.id, let hoveredEdge = hover?.2 { marked = hoveredEdge }
                encoder.setFragmentBytes(&marked, length: 4, index: 1)
                encoder.setVertexBuffer(lines, offset: 0, index: 0)
                drawBatch(batch.body,.line,batch.body.outlines.count)
            }
        }
        encoder.endEncoding()
        command.present(drawable)
        command.commit()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        redraw()
    }

    var onTranslate: ((UUID,SIMD3<Double>) -> Void)?
    private var axisDrag: (id: UUID, handle: ViewportOverlay.Handle, start: CGPoint)?

    func cancelTranslation() {
        guard axisDrag != nil else { return }
        axisDrag = nil
        overlay.translation = .zero
        redraw()
    }

    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) {
        if axisDrag != nil && event.keyCode == 53 { cancelTranslation() }
        else { super.keyDown(with: event) }
    }
    override func cancelOperation(_ sender: Any?) { cancelTranslation() }

    private func updateTranslation(_ event: NSEvent) {
        guard let drag = axisDrag else { return }
        let p = overlay.convert(event.locationInWindow,from:nil)
        let delta = SIMD2(Float(p.x-drag.start.x),Float(p.y-drag.start.y))
        let unit = drag.handle.unit
        let mm = dot(delta,unit) / length_squared(unit)
        let step: Float = event.modifierFlags.contains(.shift) ? 1 : 0.01
        overlay.translation[drag.handle.index] = max(-10000,min(10000,(mm/step).rounded()*step))
        redraw()
    }

    var onPress: ((UUID,UInt32,Double) -> Void)?
    private var pressStart: (UUID,UInt32,CGFloat)?
    override func mouseDown(with event: NSEvent) {
        dragged = false
        pressStart = nil
        cancelTranslation()
        let p = overlay.convert(event.locationInWindow,from:nil)
        if !event.modifierFlags.contains(.option), let handle = overlay.handle(at:p), let body = overlay.body {
            window?.makeFirstResponder(self)
            axisDrag = (body.id,handle,p)
            hover = nil
            return
        }
        if event.modifierFlags.contains([.shift,.option]), let (id,face,_) = hit(event) {
            pressStart = (id,face,event.locationInWindow.y)
        }
    }
    override func mouseDragged(with event: NSEvent) {
        dragged = true
        if axisDrag != nil { updateTranslation(event); return }
        if pressStart != nil { return }
        hover = nil
        if event.modifierFlags.contains(.shift) {
            translate(event)
        } else {
            changeView?("Libre")
            azimuth -= Float(event.deltaX) * 0.009
            elevation = min(1.56, max(-1.56, elevation + Float(event.deltaY) * 0.009))
        }
        redraw()
    }
    var onContext: ((UUID, UInt32, FaceAction) -> Void)?
    private var contextHit: (UUID,UInt32)?
    override func rightMouseDown(with event: NSEvent) { dragged = false }
    override func rightMouseDragged(with event: NSEvent) { dragged = true; translate(event) }
    override func rightMouseUp(with event: NSEvent) {
        guard !dragged, onContext != nil, let (id,face,_) = hit(event) else { return }
        contextHit = (id,face)
        defer { contextHit = nil }
        let menu = NSMenu()
        for action in FaceAction.allCases {
            let item = menu.addItem(withTitle: action.rawValue, action: #selector(chooseFaceAction(_:)), keyEquivalent: "")
            item.target = self
        }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
    @objc private func chooseFaceAction(_ sender: NSMenuItem) {
        guard let (id,face) = contextHit, let action = FaceAction(rawValue: sender.title) else { return }
        onContext?(id,face,action)
    }

    private func translate(_ event: NSEvent) {
        pan += SIMD2(Float(event.deltaX / max(1, bounds.width)),
                     Float(-event.deltaY / max(1, bounds.height))) * 2
        redraw()
    }

    override func scrollWheel(with event: NSEvent) {
        magnify(Float(event.scrollingDeltaY) * 0.018)
    }
    override func magnify(with event: NSEvent) { magnify(Float(event.magnification)) }
    private func magnify(_ delta: Float) {
        guard axisDrag == nil else { return }
        zoom = min(30, max(0.05, zoom * exp(delta)))
        redraw()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited],
                                  owner: self, userInfo: nil)
        tracking = area
        addTrackingArea(area)
    }

    override func mouseExited(with event: NSEvent) { hover = nil; needsDisplay = true }
    override func mouseMoved(with event: NSEvent) {
        let point = overlay.convert(event.locationInWindow, from: nil)
        let next = overlay.preset(at: point) == nil ? hit(event) : nil
        if next?.0 != hover?.0 || next?.1 != hover?.1 || next?.2 != hover?.2 { hover = next; needsDisplay = true }
    }

    override func mouseUp(with event: NSEvent) {
        if let drag = axisDrag {
            updateTranslation(event)
            let shift = (SIMD3<Double>(overlay.translation) * 100.0).rounded(.toNearestOrAwayFromZero) / 100.0
            cancelTranslation()
            if dragged && shift != .zero { onTranslate?(drag.id,shift) }
            return
        }
        if let (id,face,start) = pressStart {
            pressStart = nil
            let dy = event.locationInWindow.y-start
            guard abs(dy) >= 2, bounds.height > 0, scale.y > 0 else { return }
            let mm = (Double(dy)*200 / (Double(bounds.height)*Double(scale.y))).rounded()/100
            if mm != 0 { onPress?(id,face,mm) }
            return
        }
        guard !dragged, bounds.width > 0, bounds.height > 0 else { return }
        if let preset = overlay.preset(at: overlay.convert(event.locationInWindow, from: nil)) {
            changeView?(preset)
            return
        }
        let result = hit(event)
        if event.modifierFlags.contains(.option), result?.2 == nil { NSSound.beep(); return }
        pick?(result?.0, result?.2 == nil ? result?.1 : nil, result?.2, event.modifierFlags.contains(.command))
    }

    private func hit(_ event: NSEvent) -> (UUID, UInt32, UInt32?)? {
        guard playback == nil else { return nil }
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let click = convert(event.locationInWindow, from: nil)
        let y = isFlipped ? bounds.height - click.y : click.y
        let ndc = SIMD2(Float(click.x / bounds.width), Float(y / bounds.height)) * 2 - 1
        let (right, up, eye) = basis
        let local = (ndc - pan) / scale
        let origin = center + right * local.x + up * local.y + eye * radius * 3
        var best = Float.infinity
        var result: (Body, UInt32)?
        for batch in batches {
            let vertices = batch.body.vertices
            let origin = origin - offset(batch.body)
            for index in stride(from: 0, to: vertices.count, by: 3) {
                let a = vertices[index], b = vertices[index + 1], c = vertices[index + 2]
                let p = SIMD3(a.x, a.y, a.z)
                let edge1 = SIMD3(b.x, b.y, b.z) - p
                let edge2 = SIMD3(c.x, c.y, c.z) - p
                let crossRay = cross(-eye, edge2)
                let determinant = dot(edge1, crossRay)
                guard abs(determinant) > 1e-8 else { continue }
                let offset = origin - p
                let u = dot(offset, crossRay) / determinant
                let q = cross(offset, edge1)
                let v = dot(-eye, q) / determinant
                let t = dot(edge2, q) / determinant
                if u >= 0, v >= 0, u + v <= 1, t >= 0, t < best {
                    best = t
                    result = (batch.body, a.face)
                }
            }
        }
        guard let (body, face) = result else { return nil }
        let tolerance = 16 / (Float(bounds.width) * scale.x)
        let edge = event.modifierFlags.contains(.option)
            ? body.nearestEdge(to: origin - offset(body) - eye * best, within: tolerance) : nil
        return (body.id, face, edge)
    }

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Vertex { packed_float3 position; uint face; };
    struct Raster { float4 screen [[position]]; float3 world; uint face [[flat]]; uint highlight [[flat]]; };
    vertex Raster projectVertex(uint i [[vertex_id]], device Vertex *vertices [[buffer(0)]],
                                constant float4x4 &matrix [[buffer(1)]],
                                constant uint &highlight [[buffer(2)]],
                                constant float4x4 &pose [[buffer(3)]]) {
        float3 p = (pose * float4(vertices[i].position, 1)).xyz;
        return {matrix * float4(p, 1), p, vertices[i].face, highlight};
    }
    fragment float4 shadeFragment(Raster in [[stage_in]], constant float3 &tint [[buffer(0)]],
                                  constant uint &hovered [[buffer(1)]]) {
        if (in.highlight == 0xfffffffc)
            return in.face == hovered ? float4(1.0, 0.6, 0.05, 1) : float4(0.07, 0.12, 0.17, 1);
        if (in.highlight == 0xfffffffd) {
            switch (in.face) {
                case 1: return float4(0.68, 0.29, 0.29, 1);
                case 2: return float4(0.25, 0.61, 0.47, 1);
                case 3: return float4(0.32, 0.53, 0.88, 1);
                default: return float4(0.19, 0.23, 0.29, 1);
            }
        }
        float3 n = normalize(cross(dfdx(in.world), dfdy(in.world)));
        float lighting = 0.38 + 0.58 * abs(dot(n, normalize(float3(0.4, -0.5, 0.85))));
        float3 color = in.face == in.highlight ? float3(0.96, 0.58, 0.21) :
            (in.highlight == 0xfffffffe ? mix(tint, float3(0.18, 0.80, 1.0), 0.55) : tint);
        if (in.face == hovered && in.face != in.highlight) color = mix(color, float3(1.0), 0.32);
        return float4(color * lighting, 1);
    }
    """
}
