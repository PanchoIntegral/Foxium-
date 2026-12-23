import AppKit
import OSLog
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class Workspace: ObservableObject {
    @Published private(set) var project = Project()
    @Published private(set) var bodies: [Body] = []
    @Published private(set) var revision = 0
    @Published private(set) var meshRevision = 0
    @Published private(set) var busy = false
    @Published var issue: String?
    @Published private(set) var selectionIDs: [UUID] = []
    var selected: UUID? {
        get { selectionIDs.first }
        set { selectionIDs = newValue.map { [$0] } ?? []; face = nil; edge = nil }
    }

    func select(_ ids: Set<UUID>) {
        let visible = Set(bodies.map(\.id))
        if ids.count <= 1 { selected = ids.first; return }
        let retained = selectionIDs.filter { ids.contains($0) && visible.contains($0) }
        let added = bodies.map(\.id).filter { ids.contains($0) && !retained.contains($0) }
        selectionIDs = retained + added
        face = nil
        edge = nil
    }

    @Published var face: UInt32?
    @Published var edge: UInt32?
    @Published private(set) var location: URL?
    @Published private(set) var dirty = false
    @Published private(set) var session: AgentSession?
    @Published private(set) var preview: [Body]?
    @Published private(set) var featurePreview: [Body]?
    private var previewOwner: UUID?
    private var previewRequest: UUID?
    @Published private(set) var pendingAgentPlan: UUID?
    private var candidate: Project?
    private let now: () -> Date

    init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    private(set) var audit: [String] = []
    private var undo: [Project] = []
    private var redo: [Project] = []
    var canUndo: Bool { !undo.isEmpty && !busy }
    var canRedo: Bool { !redo.isEmpty && !busy }

    private func work<T>(_ action: @escaping () throws -> T, failed: @escaping () -> Void = {}, done: @escaping (T) -> Void) {
        guard !busy else { return }
        busy = true
        Kernel.queue.async {
            let result = Result { try action() }
            DispatchQueue.main.async {
                self.busy = false
                switch result {
                case .success(let value): done(value)
                case .failure(let error): self.issue = error.localizedDescription; failed()
                }
            }
        }
    }

    private func install(_ candidate: Project, _ output: [Body], select: UUID?) {
        clearFeaturePreview()
        if let plan = pendingAgentPlan { finishPlan(plan, "stale_revision") }
        project = candidate
        bodies = output
        revision += 1
        meshRevision += 1
        selected = select
        face = nil
    }

    private func projectEditing(_ feature: Feature) -> Project {
        var next = project
        if let index = next.features.firstIndex(where: { $0.id == feature.id }) {
            next.features[index] = feature
        } else {
            next.features.append(feature)
            if case .transform(let base, let placement) = feature.operation, base == selected {
                for id in selectionIDs.dropFirst() {
                    next.features.append(Feature(operation: .transform(id, placement)))
                }
            }
        }
        return next
    }

    func checkFit() {
        guard selectionIDs.count == 2 else { return }
        let snapshot = project, ids = selectionIDs
        work({ try Kernel.overlap(snapshot,ids[0],ids[1]) }) { volume in
            self.issue = volume > 1e-7 ? "Interferencia de \(volume.formatted()) mm³." : "Sin volumen en común."
        }
    }

    func loadFace(_ support: SketchSupport, done: @escaping ([SIMD2<Double>]) -> Void) {
        let snapshot = project
        work({ try Kernel.faceTriangles(snapshot, support: support) }, done: done)
    }

    func previewFeature(_ feature: Feature) {
        guard !busy, pendingAgentPlan == nil else { return }
        clearFeaturePreview()
        let request = UUID()
        previewOwner = feature.id
        previewRequest = request
        let candidate = projectEditing(feature)
        work({ try Kernel.bodies(candidate) }, failed: {
            if self.previewRequest == request { self.previewRequest = nil }
        }) { output in
            guard self.previewRequest == request else { return }
            self.featurePreview = output
            self.meshRevision += 1
        }
    }

    func clearFeaturePreview(for feature: UUID) {
        if previewOwner == feature { clearFeaturePreview() }
    }

    func clearFeaturePreview() {
        previewOwner = nil
        previewRequest = nil
        if featurePreview != nil {
            featurePreview = nil
            meshRevision += 1
        }
    }

    func apply(_ feature: Feature, onCommit: @escaping () -> Void = {}) {
        guard !busy else { return }
        clearFeaturePreview()
        let candidate = projectEditing(feature)
        work({ try Kernel.bodies(candidate) }) { output in
            self.undo.append(self.project)
            if self.undo.count > 20 { self.undo.removeFirst() }
            self.redo.removeAll()
            let added = candidate.features.dropFirst(self.project.features.count)
            self.install(candidate, output, select: feature.id)
            if added.count > 1 { self.selectionIDs = added.map(\.id) }
            self.dirty = true
            onCommit()
        }
    }

    func moveHistory(back: Bool) {
        guard let candidate = (back ? undo : redo).last else { return }
        work({ try Kernel.bodies(candidate) }) { output in
            if back {
                self.redo.append(self.project)
                self.undo.removeLast()
            } else {
                self.undo.append(self.project)
                self.redo.removeLast()
            }
            self.install(candidate, output, select: output.last?.id)
            self.dirty = true
        }
    }

    func confirmDiscard() -> Bool {
        guard dirty else { return true }
        let alert = NSAlert()
        alert.messageText = "¿Descartar los cambios sin guardar?"
        alert.addButton(withTitle: "Cancelar")
        alert.addButton(withTitle: "Descartar")
        return alert.runModal() == .alertSecondButtonReturn
    }

    func new() {
        guard !busy, confirmDiscard() else { return }
        replace(with: Project(), bodies: [], url: nil)
    }

    private func replace(with next: Project, bodies: [Body], url: URL?) {
        stopAgent()
        install(next, bodies, select: bodies.last?.id)
        location = url
        dirty = false
        undo.removeAll()
        redo.removeAll()
    }

    func open() {
        guard !busy, confirmDiscard() else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "foxium") ?? .json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(from: url)
    }

    func openTransmissionExample() {
        guard !busy, confirmDiscard() else { return }
        guard let url = Bundle.main.url(forResource: "Transmision",withExtension: "foxium") else {
            issue = "No se encontró el ejemplo de transmisión."
            return
        }
        open(from: url,asCopy: true)
    }

    func open(from url: URL, asCopy: Bool = false) {
        work({
            let data = try Kernel.read(url)
            let document: Project
            do { document = try JSONDecoder().decode(Project.self, from: data) }
            catch is DecodingError { throw CADFailure.message("El documento Foxium está dañado o tiene un formato incompatible.") }
            return (document, try Kernel.bodies(document))
        }) { result in
            var document = result.0
            if asCopy { document.documentId = UUID() }
            self.replace(with: document, bodies: result.1, url: asCopy ? nil : url)
        }
    }

    func save(asNew: Bool = false) {
        guard !busy else { return }
        let url: URL
        if let location, !asNew {
            url = location
        } else {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.init(filenameExtension: "foxium") ?? .json]
            panel.nameFieldStringValue = "Pieza.foxium"
            guard panel.runModal() == .OK, let chosen = panel.url else { return }
            url = chosen
        }
        save(to: url)
    }

    func save(to url: URL) {
        var snapshot = project
        // Older readers would silently ignore arcs and openings in a polygon.
        snapshot.schemaVersion = Project.currentVersion
        work({
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(snapshot)
            guard data.count <= Kernel.maxFileSize else { throw CADFailure.message("El documento supera 32 MiB.") }
            try data.write(to: url, options: .atomic)
        }) { _ in
            self.location = url
            self.dirty = false
        }
    }

    func importSTEP() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["step", "stp"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importSTEP(from: url)
    }

    func importSTEP(from url: URL) {
        work({ try Kernel.importSTEP(Kernel.read(url)) }) { data in
            self.apply(Feature(operation: .imported(data)))
        }
    }

    func export(stl: Bool, deflection: Double = 0.05) {
        guard !busy, let selected, bodies.contains(where: { $0.id == selected }),
              let url = exportDestination(stl: stl) else { return }
        export(to: url, body: selected, stl: stl, deflection: deflection)
    }

    private func exportDestination(stl: Bool) -> URL? {
        let ext = stl ? "stl" : "step"
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.init(filenameExtension: ext) ?? .data]
        panel.nameFieldStringValue = "Pieza.\(ext)"
        return panel.runModal() == .OK ? panel.url : nil
    }

    func export(to url: URL, body selected: UUID, stl: Bool, deflection: Double = 0.05,
                completion: @escaping (Bool) -> Void = { _ in }) {
        let snapshot = project
        work({
            let data = try Kernel.export(snapshot, body: selected, stl: stl, deflection: deflection)
            try data.write(to: url, options: .atomic)
        }, failed: { completion(false) }) { _ in completion(true) }
    }
}

struct EditFields: View {
    let feature: Feature
    let bodies: [Body]
    let apply: (Feature) -> Void
    let preview: (Feature) -> Void
    let invalidatePreview: () -> Void
    let canPreview: Bool
    @State private var operation: Operation

    private func motionField(_ label: String, _ id: UUID, _ motion: Placement,
                             _ field: WritableKeyPath<Placement, Double>) -> some View {
        number(label, motion[keyPath: field]) { value in
            var next = motion
            next[keyPath: field] = value
            return .transform(id, next)
        }
    }

    init(feature: Feature, bodies: [Body], canPreview: Bool, preview: @escaping (Feature) -> Void,
         invalidatePreview: @escaping () -> Void, apply: @escaping (Feature) -> Void) {
        self.feature = feature
        self.bodies = bodies
        self.canPreview = canPreview
        self.preview = preview
        self.invalidatePreview = invalidatePreview
        self.apply = apply
        _operation = State(initialValue: feature.operation)
    }

    private func number(_ label: String, _ value: Double, _ change: @escaping (Double) -> Operation) -> some View {
        TextField(label, value: Binding(get: { value }, set: { operation = change($0) }), format: .number)
    }

    private func planePicker(_ plane: Plane, _ change: @escaping (Plane) -> Operation) -> some View {
        Picker("Plano", selection: Binding(get: { plane }, set: { operation = change($0) })) {
            ForEach(Plane.allCases) { Text($0.title).tag($0) }
        }
    }

    private func clearance(_ set: @escaping (Double) -> Void) -> some View {
        Menu("Paso libre para tornillo") {
            ForEach(Metric.allCases, id: \.self) { metric in
                let size = metric.rawValue, mm = metric.dimensions.hole
                Button("M\(size) · Ø\(mm.formatted()) mm") { set(mm) }
            }
        }
    }

    private func drilling(_ id: UUID, _ pattern: Drilling) -> some View {
        let binding = Binding(get: { pattern }, set: { operation = .drill(id,$0) })
        return Group {
            Picker("Distribución", selection: binding.layout) {
                ForEach(Drilling.Layout.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            planePicker(pattern.plane) { plane in
                var d = pattern
                d.plane = plane
                return .drill(id,d)
            }
            TextField("Centro U", value: binding.u, format: .number)
            TextField("Centro V", value: binding.v, format: .number)
            TextField("Diámetro", value: binding.diameter, format: .number)
            clearance { binding.diameter.wrappedValue = $0 }
            Toggle("Avellanar 90°", isOn: Binding(get: { pattern.countersink != nil }, set: { on in
                binding.countersink.wrappedValue = on ? pattern.diameter * 2 : nil
            }))
            if let outer = pattern.countersink {
                TextField("Ø exterior", value: Binding(get: { outer }, set: { binding.countersink.wrappedValue = $0 }), format: .number)
                Text("Entrada desde el extremo positivo del eje. Usa una superficie superior plana.").font(.caption)
            }
            if pattern.layout == .grid {
                Stepper("Columnas · \(pattern.columns)", value: binding.columns, in: 1...64)
                Stepper("Filas · \(pattern.rows)", value: binding.rows, in: 1...64)
                TextField("Paso U", value: binding.pitchU, format: .number)
                TextField("Paso V", value: binding.pitchV, format: .number)
            } else {
                Stepper("Cantidad · \(pattern.columns)", value: binding.columns, in: 2...64)
                TextField("Radio", value: binding.radius, format: .number)
                TextField("Inicio (°)", value: binding.angle, format: .number)
            }
        }
    }

    private var edited: Feature {
        var edited = feature
        edited.operation = operation
        return edited
    }

    var body: some View {
        Form {
            switch operation {
            case .box(let x, let y, let z):
                number("Ancho X", x) { .box($0, y, z) }
                number("Largo Y", y) { .box(x, $0, z) }
                number("Altura Z", z) { .box(x, y, $0) }
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview)
            case .cylinder(let r, let h):
                number("Radio", r) { .cylinder($0, h) }
                number("Altura", h) { .cylinder(r, $0) }
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview)
            case .ellipse(let plane, let u, let v, let a, let b):
                planePicker(plane) { .ellipse($0,u,v,a,b) }
                number("Centro U", u) { .ellipse(plane,$0,v,a,b) }
                number("Centro V", v) { .ellipse(plane,u,$0,a,b) }
                number("Semieje U", a) { .ellipse(plane,u,v,$0,b) }
                number("Semieje V", b) { .ellipse(plane,u,v,a,$0) }
                SketchCanvas(plane: plane, circle: true, u: u, v: v, width: a, length: b, ellipseRadiusV: b) {
                    operation = .ellipse(plane,$0,$1,a,b)
                }
            case .sketch(let plane, let circle, let u, let v, let w, let l):
                planePicker(plane) { .sketch($0, circle, u, v, w, l) }
                number("Posición U", u) { .sketch(plane, circle, $0, v, w, l) }
                number("Posición V", v) { .sketch(plane, circle, u, $0, w, l) }
                number(circle ? "Radio" : "Ancho", w) { .sketch(plane, circle, u, v, $0, l) }
                if !circle { number("Largo", l) { .sketch(plane, circle, u, v, w, $0) } }
                SketchCanvas(plane: plane, circle: circle, u: u, v: v, width: w, length: l) { nextU, nextV in
                    operation = .sketch(plane, circle, nextU, nextV, w, l)
                }
            case .polygon(let profile):
                Text("\(profile.planeName) · \(profile.vertices.count) vértices")
            case .extrude(let id, let height), .twoSided(let id, let height, _):
                if case .twoSided(_, _, let reverse) = operation {
                    number("Altura", height) { .twoSided(id,$0,reverse) }
                    number("Lado opuesto", reverse) { .twoSided(id,height,$0) }
                    Button("Un solo sentido") { operation = .extrude(id,height) }
                } else {
                    number("Altura", height) { .extrude(id,$0) }
                    Button("Ambos sentidos") { operation = .twoSided(id,height,height) }
                }
                Button("Previsualizar") { preview(edited) }
                    .disabled(!canPreview)
            case .drill(let id, let pattern):
                drilling(id,pattern)
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview)
            case .mirror(let id, let plane, let offset):
                planePicker(plane) { .mirror(id,$0,offset) }
                number("Desfase (mm)", offset) { .mirror(id,plane,$0) }
                Text("Conserva el original y crea una copia reflejada.").font(.caption)
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview)
            case .press(let id, let face, let distance):
                Text("Cara \(face) · Positivo añade material, negativo corta.").font(.caption)
                number("Distancia (mm)",distance) { .press(id,face,$0) }
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview)
            case .bend(let bend):
                // Reads the live value: a field committing late must not restore a removed bend.
                SheetBendEditor(bend:Binding(get:{ if case .bend(let live) = operation { live } else { bend } },
                                             set:{ operation = .bend($0) }))
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview)
            case .bearing(let bearing):
                let parameters = Binding(get: { bearing },set: { operation = .bearing($0) })
                TextField("Ø interior",value: parameters.bore,format: .number)
                TextField("Ø exterior",value: parameters.outer,format: .number)
                TextField("Ancho",value: parameters.width,format: .number)
                TextField("Ø bola",value: parameters.ball,format: .number)
                Stepper("Bolas · \(bearing.count)",value: parameters.count,in: 3...48)
                Text("Dos aros y bolas sin jaula. Medidas en mm.").font(.caption)
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview)
            case .transmission(let driver,let follower,let angle):
                number("Orientación (°)",angle) { .transmission(driver,follower,$0) }
                Text("0° sitúa la rueda conducida a la derecha de la motriz. El módulo debe coincidir.").font(.caption)
                if let a = bodies.first(where: { $0.id == driver })?.motion?.wheel,
                   let b = bodies.first(where: { $0.id == follower || $0.id == feature.id })?.motion?.wheel {
                    let distance = (a.gear.pitchDiameter+b.gear.pitchDiameter)/2
                    Text("Entre ejes · \(distance.formatted()) mm")
                    Text("Dientes · \(a.gear.teeth) → \(b.gear.teeth)")
                }
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview)
            case .gear(let gear):
                let parameters = Binding(get: { gear }, set: { operation = .gear($0) })
                LabeledContent("Dientes") {
                    TextField("Dientes",value: parameters.teeth,format: .number).labelsHidden()
                    Stepper("Dientes",value: parameters.teeth,in: 18...120).labelsHidden()
                }
                TextField("Módulo (mm)",value: parameters.module,format: .number)
                TextField("Espesor",value: parameters.thickness,format: .number)
                TextField("Ø agujero",value: parameters.bore,format: .number)
                Text("Ø primitivo \(gear.pitchDiameter.formatted()) mm")
                Text("Ø exterior \((gear.pitchDiameter+2*gear.module).formatted()) mm")
                Text("18–120 dientes · Presión de 20°. Usa 0 para omitir el agujero.").font(.caption)
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview)
            case .joint(let fixed, let moving, let joint):
                let values = Binding(get: { joint }, set: { operation = .joint(fixed,moving,$0) })
                Picker("Eje",selection: values.axis) {
                    ForEach(RotationAxis.allCases,id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                if joint.kind == .hinge {
                    Text("Pivote relativo al centro de la caja envolvente del primer cuerpo (mm).").font(.caption)
                    TextField("Pivote X",value: values.pivotOffset.x,format: .number)
                    TextField("Pivote Y",value: values.pivotOffset.y,format: .number)
                    TextField("Pivote Z",value: values.pivotOffset.z,format: .number)
                }
                TextField("Mínimo",value: values.lower,format: .number)
                TextField("Máximo",value: values.upper,format: .number)
                TextField("Posición (\(joint.unit))",value: values.position,format: .number)
                if joint.lower < joint.upper && joint.lower >= -10000 && joint.upper <= 10000 {
                    Slider(value: values.position,in: joint.lower...joint.upper) { editing in
                        if !editing && canPreview { preview(edited) }
                    }.accessibilityLabel("Posición de la articulación")
                }
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview)
            case .hardware(let part, let size, let depth):
                Picker("Componente", selection: Binding(get: { part }, set: { operation = .hardware($0,size,depth) })) {
                    ForEach(Fastener.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Picker("Métrica", selection: Binding(get: { size }, set: { operation = .hardware(part,$0,depth) })) {
                    ForEach(Metric.allCases, id: \.self) { Text("M\($0.rawValue)").tag($0) }
                }
                if part.variableLength {
                    number("Longitud (mm)",depth) { .hardware(part,size,$0) }
                }
                if part != .washer {
                    Text("Paso \(size.dimensions.pitch.formatted()) mm · Rosca derecha de 60°").font(.caption)
                }
                Text("Modelo de referencia. Verifica holguras antes de fabricar.").font(.caption)
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview)
            case .mate(let fixed, let moving, let axis, let gap):
                Picker("Eje", selection: Binding(get: { axis }, set: { operation = .mate(fixed,moving,$0,gap) })) {
                    ForEach(RotationAxis.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                number("Separación",gap) { .mate(fixed,moving,axis,$0) }
                Text("Centra el segundo cuerpo sobre el extremo positivo del primero según sus cajas envolventes.").font(.caption)
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview)
            case .loft(let from, let to, let height):
                number("Distancia",height) { .loft(from,to,$0) }
                Text("El segundo perfil se desplaza a lo largo de la normal al plano.").font(.caption)
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview)
            case .sweep(let id, let radius):
                number("Radio (mm)",radius) { .sweep(id,$0) }
                Text("La sección circular recorre el perfil de P1 al último punto, omitiendo el cierre.").font(.caption)
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview)
            case .revolve(let id, let angle):
                number("Giro (°)", angle) { .revolve(id,$0) }
                Text("Eje V del boceto. El perfil debe estar en U ≥ 0.").font(.caption)
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview)
            case .relief(let id, let depth, let cut):
                Picker("Operación", selection: Binding(get: { cut }, set: { operation = .relief(id,depth,$0) })) {
                    Text("Cortar").tag(true)
                    Text("Añadir").tag(false)
                }.pickerStyle(.segmented)
                number("Profundidad", depth) { .relief(id,$0,cut) }
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview)
            case .hole(let id, let plane, let u, let v, let diameter):
                planePicker(plane) { .hole(id, $0, u, v, diameter) }
                number("Centro U", u) { .hole(id, plane, $0, v, diameter) }
                number("Centro V", v) { .hole(id, plane, u, $0, diameter) }
                number("Diámetro", diameter) { .hole(id, plane, u, v, $0) }
                clearance { operation = .hole(id,plane,u,v,$0) }
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview)
            case .detail(let id, let detail, let size):
                Text(detail.scope).foregroundStyle(.secondary)
                number(detail.kind.dimension + " (mm)", size) { .detail(id, detail, $0) }
                if detail.kind == .shell {
                    Text("Se elimina la cara elegida y las paredes crecen hacia dentro.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview)
            case .transform(let id, let motion):
                motionField("X (mm)", id, motion, \.x)
                motionField("Y (mm)", id, motion, \.y)
                motionField("Z (mm)", id, motion, \.z)
                Picker("Eje", selection: Binding(get: { motion.axis }, set: { axis in
                    var next = motion
                    next.axis = axis
                    operation = .transform(id, next)
                })) {
                    ForEach(RotationAxis.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                motionField("Giro (°)", id, motion, \.degrees)
                Text("Giro alrededor del centro de cada cuerpo antes del desplazamiento.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Previsualizar") { preview(edited) }.disabled(!canPreview)
            case .cut(let base, let tool), .common(let base, let tool), .fuse(let base, let tool):
                if let index = bodies.firstIndex(where: { $0.id == base }) {
                    Text("Base · Cuerpo \(index + 1)")
                    Picker("Herramienta", selection: Binding(get: { tool }, set: { id in
                        switch operation {
                        case .cut: operation = .cut(base, id)
                        case .fuse: operation = .fuse(base, id)
                        default: operation = .common(base, id)
                        }
                    })) {
                        ForEach(Array(bodies.enumerated()), id: \.element.id) { index, body in
                            if body.id != base { Text("Cuerpo \(index + 1)").tag(body.id) }
                        }
                    }
                    Button("Previsualizar") { preview(edited) }.disabled(!canPreview)
                } else {
                    Text("Edita las operaciones anteriores para modificar los cuerpos de entrada.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            case .imported:
                Text("Sólido base importado")
            }
            if case .polygon = operation {
                Button("Editar boceto…") { apply(edited) }
            } else {
                Button("Aplicar") { apply(edited) }.keyboardShortcut(.defaultAction)
            }
        }
        .onChange(of: operation) { _, _ in invalidatePreview() }
        .onDisappear(perform: invalidatePreview)
    }
}

private struct EditorIdentity: Hashable {
    let feature: UUID
    let revision: Int
}

private struct ToolLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 4) {
            configuration.icon.font(.system(size: 16, weight: .medium)).frame(height: 19)
            configuration.title.font(.system(size: 11, weight: .medium)).lineLimit(1)
        }
        .frame(minWidth: 51).padding(.horizontal, 4).padding(.vertical, 5)
        .contentShape(Rectangle())
    }
}

struct WorkspaceView: View {
    @ObservedObject var store: Workspace
    @State private var draft: Feature?
    @State private var assistant = false
    @State private var partsReport: PartsReport?
    @State private var drawing = false
    @State private var simulating = false
    @State private var exploding = false
    @State private var milling = false
    @State private var surfacing = false
    @State private var analyzingBar = false
    @State private var faceTriangles: [SIMD2<Double>] = []
    @State private var polygonEditor: Feature?
    @State private var camera = "Isométrica"
    @State private var cameraAction = 0
    @State private var deflection = 0.05
    @State private var showGrid = true
    @State private var showAxes = true
    @State private var showDimensions = false
    @State private var showEdges = true
    @State private var showHistory = true
    @State private var showInspector = true

    private func orient(_ preset: String) {
        if preset == "Libre" && camera == preset { return }
        camera = preset
        cameraAction += 1
    }

    private func startDetail(_ kind: DetailKind, all: Bool = false) {
        guard let body = bodySelection else { return }
        let face = store.face.map { $0 + 1 } ?? 0
        let detail = Detail(kind: kind, face: all ? 0 : face, edge: all ? 0 : store.edge ?? 0)
        draft = Feature(operation: .detail(body.id, detail, kind == .shell ? 2 : 1))
    }

    private func transform(copy: Bool) {
        guard let body = bodySelection else { return }
        let offset = copy ? min(10000, body.dimensions.x + 5) : 0
        draft = Feature(operation: .transform(body.id, Placement(x: offset, copy: copy)))
    }

    private func combine(_ make: (UUID, UUID) -> Operation) {
        guard let base = store.selected,
              let tool = store.selectionIDs.dropFirst().first ?? store.bodies.first(where: { $0.id != base })?.id else { return }
        draft = Feature(operation: make(base, tool))
    }

    private var highlighted: Set<UUID> {
        if let preview = store.featurePreview, let draft {
            let previous = Set(store.bodies.map(\.id))
            return Set(preview.map(\.id)).subtracting(previous).union([draft.id])
        }
        return Set(store.selectionIDs)
    }

    private var selection: Feature? { store.project.features.first { $0.id == store.selected } }
    private var bodySelection: Body? { store.bodies.first { $0.id == store.selected } }
    private var isSketch: Bool {
        switch selection?.operation {
        case .polygon(let p): !p.isPath
        case .sketch, .ellipse: true
        default: false
        }
    }

    private var workspace: some View {
        HSplitView {
            if showHistory {
                List(selection: Binding(get: { Set(store.selectionIDs) }, set: { ids in draft = nil; store.select(ids) })) {
                    Section("Historial") {
                        ForEach(store.project.features) { feature in
                            if let index = store.bodies.firstIndex(where: { $0.id == feature.id }) {
                                Label("\(feature.title) · \(index + 1)", systemImage: "cube").tag(feature.id)
                            } else {
                                Label(feature.title, systemImage: "square.stack").tag(feature.id)
                            }
                        }
                    }
                }
                .frame(minWidth: 155, idealWidth: 195, maxWidth: 260)
            }
            VStack(spacing: 0) {
                Viewport(bodies: store.preview ?? store.featurePreview ?? store.bodies, revision: store.meshRevision,
                         showAxes: showAxes && draft == nil && !store.busy && store.preview == nil && store.featurePreview == nil,
                         onTranslate: { id, shift in
                    guard !store.busy, store.selected == id, store.selectionIDs.count == 1 else { return }
                    let placement = Placement(x: shift.x,y: shift.y,z: shift.z)
                    let feature = Feature(operation: .transform(id,placement))
                    draft = feature
                    store.previewFeature(feature)
                }, onPress: { id, face, distance in
                    guard !store.busy, store.preview == nil, store.featurePreview == nil else { return }
                    store.selected = id
                    store.face = face
                    let feature = Feature(operation: .press(id,face+1,distance))
                    draft = feature
                    store.previewFeature(feature)
                }, onContext: { id, face, action in
                    guard !store.busy, store.preview == nil, store.featurePreview == nil else { return }
                    store.selected = id
                    store.face = face
                    switch action {
                    case .press: draft = Feature(operation: .press(id,face+1,2))
                    case .sketch: openProfile(Feature(operation: .polygon(PolygonSketch(support: SketchSupport(body: id,face: face+1)))))
                    case .shell: startDetail(.shell)
                    case .round: startDetail(.fillet)
                    case .move: transform(copy: false)
                    case .copy: transform(copy: true)
                    }
                }, selected: highlighted, showEdges: showEdges, showDimensions: showDimensions, changeView: orient,
                         face: store.featurePreview == nil ? store.face : nil,
                         edge: store.featurePreview == nil ? store.edge : nil, camera: camera, cameraAction: cameraAction, showGrid: showGrid) { id, face, edge, extend in
                    guard store.preview == nil, store.featurePreview == nil else { return }
                    draft = nil
                    if extend, let id {
                        store.select(Set(store.selectionIDs).symmetricDifference([id]))
                    } else {
                        store.selected = id
                        store.face = face
                        store.edge = edge
                    }
                }
                .overlay(alignment: .topLeading) {
                    Text(camera == "Ajustar" ? "Vista 3D" : camera)
                        .font(.caption).foregroundStyle(.white.opacity(0.8)).padding(12)
                }
                if let id = store.pendingAgentPlan {
                    HStack {
                        if let preview = store.preview {
                            Text("Propuesta MCP · " + preview.map {
                                $0.volume.formatted(.number.precision(.fractionLength(0...2))) + " mm³"
                            }.joined(separator: " / "))
                        } else if let plan = store.session?.plans[id],
                                  let index = store.bodies.firstIndex(where: { $0.id == plan.bodyId }) {
                            Text("Exportar cuerpo \(index + 1) a \(plan.format?.uppercased() ?? "") · MCP")
                        }
                        Spacer()
                        Button("Cancelar") { store.resolveAgent(approve: false) }
                        Button("Aprobar…") { store.resolveAgent(approve: true) }
                            .disabled(store.busy)
                    }
                    .padding(10)
                }
                if store.featurePreview != nil {
                    HStack {
                        Text("Vista previa")
                        Spacer()
                        Button("Ocultar") { store.clearFeaturePreview() }
                    }
                    .padding(10)
                }
                Divider()
                HStack {
                    Text("mm")
                    Spacer()
                    if store.busy { ProgressView().controlSize(.small); Text("Calculando…") }
                    else if store.selectionIDs.count > 1 { Text("\(store.selectionIDs.count) seleccionados") }
                    else { Text(store.bodies.count == 1 ? "1 cuerpo" : "\(store.bodies.count) cuerpos") }
                }
                .font(.caption).foregroundStyle(.secondary).padding(8)
            }
            .frame(minWidth: 350, maxWidth: .infinity, maxHeight: .infinity)
            if showInspector { inspector }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            tools.background(.bar)
            Divider()
            workspace
        }
        .frame(minWidth: 790, minHeight: 460)
        .navigationTitle((store.location?.deletingPathExtension().lastPathComponent ?? "Pieza sin título")
                         + (store.dirty ? " •" : ""))
        .sheet(item:$partsReport) { report in PartsSheet(report:report) }
        .sheet(isPresented: $drawing) {
            if let body = bodySelection {
                DrawingSheet(project: store.project, part: body,
                             title: store.location?.deletingPathExtension().lastPathComponent ?? "Pieza sin título")
            }
        }
        .metalSheet(isPresented: $simulating) {
            Simulation(bodies: store.bodies)
        }
        .metalSheet(isPresented: $exploding) {
            ExplodedView(bodies: store.bodies, selected: Set(store.selectionIDs))
        }
        .metalSheet(isPresented: $surfacing) { SurfacePreview() }
        .sheet(isPresented: $milling) {
            if case .bend(let bend) = selection?.operation { ToolpathPreview(bend: bend) }
        }
        .sheet(isPresented: $analyzingBar) {
            if let feature = selection, let part = bodySelection {
                BarAnalysisView(feature: feature, material: part.material)
            }
        }
        .sheet(isPresented: $assistant) {
            AssistantSheet(bodyID: store.selectionIDs.count == 1 ? bodySelection?.id : nil) { feature in
                draft = feature
                showInspector = true
                store.previewFeature(feature)
            }
        }
        .sheet(item: $polygonEditor) { feature in
            if case .polygon(let profile) = feature.operation {
                PolygonEditor(store: store, feature: feature, profile: profile, triangles: faceTriangles)
            }
        }
        .onChange(of: store.revision) { _, _ in draft = nil }
        .onChange(of: draft?.id) { _, id in if id != nil { showInspector = true } }
        .alert("Foxium", isPresented: Binding(get: { polygonEditor == nil && store.issue != nil }, set: { if !$0 { store.issue = nil } })) {
            Button("Aceptar") { store.issue = nil }
        } message: { Text(store.issue ?? "") }
    }

    private var canSimulate: Bool {
        draft == nil && !store.busy && store.featurePreview == nil && store.pendingAgentPlan == nil &&
            store.bodies.contains { $0.motion != nil }
    }

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if canSimulate {
                    Button("Simular mecanismo",systemImage:"play.circle") { simulating = true }
                }
                if store.selectionIDs.count > 1 && draft == nil {
                    Text("\(store.selectionIDs.count) cuerpos seleccionados").font(.headline)
                    Text("Usa Transformar o Combinar. Para restar, selecciona primero el cuerpo base.")
                        .foregroundStyle(.secondary)
                } else if let feature = draft ?? selection {
                    Text(feature.title).font(.headline)
                    EditFields(feature: feature, bodies: store.bodies,
                               canPreview: store.pendingAgentPlan == nil,
                               preview: store.previewFeature,
                               invalidatePreview: { store.clearFeaturePreview(for: feature.id) }) { edited in
                        if case .polygon = edited.operation { openProfile(edited) }
                        else { store.apply(edited) { draft = nil } }
                    }
                    .id(EditorIdentity(feature: feature.id, revision: store.revision))
                    if draft != nil { Button("Cancelar") { draft = nil } }
                    if let body = bodySelection, draft == nil {
                        Divider()
                        Text("Mediciones").font(.headline)
                        Text(body.dimensions.indices.map {
                            body.dimensions[$0].formatted(.number.precision(.fractionLength(0...3)))
                        }.joined(separator: " × ") + " mm")
                        Text(body.volume.formatted(.number.precision(.fractionLength(0...3))) + " mm³")
                        if let face = store.face { Text("Cara \(face + 1)") }
                        if let edge = store.edge { Text("Arista \(edge)") }
                        Text("Arrastra una flecha para mover. ⇧ ajusta a 1 mm. Clic derecho para operaciones de cara. ⇧⌥ + arrastre vertical para extruir. ⌥ + clic para elegir una arista.")
                            .font(.caption).foregroundStyle(.secondary)
                        Picker("Acabado", selection: Binding(get: { body.finish }, set: { finish in
                            var next = feature
                            next.finish = finish
                            store.apply(next)
                        })) {
                            ForEach(Finish.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        MaterialEditor(feature: feature, current: body.material) { store.apply($0) }
                            .id("material-\(feature.id)-\(store.revision)")
                        LabeledContent("Deflexión STL (mm)") {
                            TextField("Deflexión", value: $deflection, format: .number)
                                .labelsHidden().frame(width: 72)
                        }
                    }
                } else {
                    Text("Selecciona una operación o crea un sólido.").foregroundStyle(.secondary)
                }
                Spacer()
            }
            .disabled(store.busy)
            .padding(14)
        }
        .frame(minWidth: 230, idealWidth: 265, maxWidth: 340)
    }

    private var tools: some View {
        HStack(spacing: 5) {
            Menu("MCP", systemImage: "point.3.connected.trianglepath.dotted") {
                if let session = store.session {
                    Button("Copiar variables de conexión") {
                        let pasteboard = NSPasteboard.general
                        pasteboard.clearContents()
                        pasteboard.setString("FOXIUM_SOCKET=\(session.path)\nFOXIUM_TOKEN=\(session.token)", forType: .string)
                    }
                    Button("Revocar sesión") { store.stopAgent() }
                } else {
                    Button("Autorizar documento actual") { store.startAgent() }
                }
            }
            Divider().frame(height: 28)
            Button("Asistente", systemImage: "sparkles") { assistant = true }
                .disabled(store.busy || store.pendingAgentPlan != nil || draft != nil)
            Menu("Crear", systemImage: "plus") {
                Button("Chapa plegada…") { draft = Feature(operation:.bend(SheetBend())) }
                Menu("Componentes mecánicos") {
                    Button("Rodamiento de bolas…") { draft = Feature(operation: .bearing(Bearing())) }
                    Button("Engranaje recto…") { draft = Feature(operation: .gear(SpurGear())) }
                    Divider()
                    ForEach(Fastener.allCases, id: \.self) { part in
                        Button(part.rawValue + "…") { draft = Feature(operation: .hardware(part,.m6,16)) }
                    }
                }
                Button("Caja") { draft = .init(operation: .box(60, 40, 10)) }
                Button("Cilindro") { draft = .init(operation: .cylinder(10, 10)) }
                Divider()
                sketchCommands
            }
            .disabled(store.busy)
            Menu("Boceto", systemImage: "pencil.and.ruler") {
                sketchCommands
                Divider()
                Button("Superficie NURBS (vista previa)…") { surfacing = true }
            }
            .disabled(store.busy)
            Button("Extruir", systemImage: "arrow.up.square") {
                if let selection {
                    if case .polygon(let profile) = selection.operation, profile.support != nil {
                        draft = .init(operation: .relief(selection.id,2,true))
                    } else { draft = .init(operation: .extrude(selection.id, 10)) }
                }
            }
            .disabled(!isSketch || store.busy)
            Button("Perforar", systemImage: "circle.dashed") {
                if let body = bodySelection {
                    let middle = (body.minimum + body.maximum) / 2
                    draft = .init(operation: .hole(body.id, .xy, Double(middle.x), Double(middle.y), 8))
                }
            }
            .disabled(bodySelection == nil || store.selectionIDs.count != 1 || store.busy)
            Menu("Detalles", systemImage: "cube.transparent") {
                if store.edge != nil || store.face != nil {
                    Section(store.edge != nil ? "Arista seleccionada" : "Contorno de la cara") {
                        Button("Redondear…") { startDetail(.fillet) }
                        Button("Chaflán…") { startDetail(.chamfer) }
                    }
                }
                Section("Todas las aristas") {
                    Button("Redondear todas…") { startDetail(.fillet, all: true) }
                    Button("Chaflán en todas…") { startDetail(.chamfer, all: true) }
                }
                Divider()
                Button("Vaciar por la cara seleccionada…") { startDetail(.shell) }
                    .disabled(store.face == nil)
            }
            .help("Detalles · Redondeo, chaflán y vaciado")
            .disabled(bodySelection == nil || store.selectionIDs.count != 1 || store.busy)
            Menu("Transformar", systemImage: "move.3d") {
                Button("Simetría…") {
                    if let body = bodySelection { draft = Feature(operation: .mirror(body.id,.yz,0)) }
                }
                Button("Patrón de agujeros y avellanado…") {
                    if let body = bodySelection {
                        let center = (body.minimum + body.maximum)/2
                        let pattern = Drilling(u: Double(center.x),v: Double(center.y),
                                               pitchU: body.dimensions.x/2,pitchV: body.dimensions.y/2)
                        draft = Feature(operation: .drill(body.id,pattern))
                    }
                }
                Button("Mover y girar…", systemImage: "arrow.triangle.2.circlepath") { transform(copy: false) }
                Button("Duplicar…", systemImage: "plus.square.on.square") { transform(copy: true) }
            }.disabled(bodySelection == nil || store.busy)
            Menu("Combinar", systemImage: "square.on.square") {
                Button("Acoplar engranajes…") { combine { .transmission($0,$1,0) } }
                    .disabled(store.selectionIDs.count != 2 || store.bodies.filter {
                        store.selectionIDs.contains($0.id) && $0.motion?.wheel != nil
                    }.count != 2)
                Menu("Articulación") {
                    ForEach(Joint.Kind.allCases,id: \.self) { kind in
                        Button(kind.rawValue + "…") {
                            guard let base = bodySelection else { return }
                            let center = SIMD3<Double>((base.minimum + base.maximum)/2)
                            let joint = Joint(kind: kind,referenceCenter: center)
                            combine { .joint($0,$1,joint) }
                        }
                    }
                }.disabled(store.selectionIDs.count != 2)
                Button("Ensamblar por eje…") { combine { .mate($0,$1,.z,0) } }
                    .disabled(store.selectionIDs.count != 2)
                Button("Comprobar interferencia") { store.checkFit() }
                    .disabled(store.selectionIDs.count != 2)
                Divider()
                Button("Unir") { combine(Operation.fuse) }
                Button("Restar") { combine(Operation.cut) }
                Button("Intersección") { combine(Operation.common) }
            }.disabled(bodySelection == nil || store.bodies.count < 2 || store.selectionIDs.count > 2 || store.busy)
            Menu("Vista", systemImage: "eye") {
                Button("Lista de componentes y masa…") {
                    partsReport = PartsReport(project:store.project,parts:store.bodies)
                }.disabled(store.bodies.isEmpty || store.busy)
                Button("Análisis del cuerpo seleccionado…") {
                    if let part = bodySelection { partsReport = PartsReport(project:store.project,parts:[part]) }
                }.disabled(bodySelection == nil || store.selectionIDs.count != 1 || store.busy)
                Button("Análisis de barra 1D…") { analyzingBar = true }
                    .disabled(bodySelection == nil || store.selectionIDs.count != 1 || store.busy)
                Button("Simular mecanismo…") { simulating = true }
                    .disabled(!canSimulate)
                Button("Vista explosionada…") { exploding = true }
                    .disabled(store.bodies.isEmpty || draft != nil || store.busy || store.featurePreview != nil || store.pendingAgentPlan != nil)
                Divider()
                Toggle("Historial", isOn: $showHistory)
                Toggle("Inspector", isOn: $showInspector)
                Divider()
                Toggle("Manipulador XYZ",isOn: $showAxes)
                Toggle("Aristas", isOn: $showEdges)
                Toggle("Cotas del cuerpo", isOn: $showDimensions)
                Toggle("Cuadrícula y ejes", isOn: $showGrid)
                Divider()
                ForEach(["Ajustar", "Isométrica", "Superior", "Inferior", "Frontal", "Posterior", "Lateral", "Izquierda"], id: \.self) { preset in
                    Button(preset) { orient(preset) }
                }
            }
            Menu("Exportar", systemImage: "square.and.arrow.up") {
                Button("STL…") { store.export(stl: true, deflection: deflection) }
                Button("STEP…") { store.export(stl: false) }
                Divider()
                if case .bend(let bend) = selection?.operation {
                    Button("Desarrollo de chapa · DXF de corte…") {
                        let panel = NSSavePanel()
                        panel.allowedContentTypes = [UTType(filenameExtension:"dxf") ?? .data]
                        panel.nameFieldStringValue = "Desarrollo.dxf"
                        guard panel.runModal() == .OK, let url = panel.url else { return }
                        do { try bend.flatDXF().write(to:url,options:.atomic) }
                        catch { store.issue = error.localizedDescription }
                    }
                    Button("Simular fresado exterior del desarrollo…") { milling = true }
                }
                Button("Plano técnico 2D · PDF y DXF…") { drawing = true }
            }
            .disabled(bodySelection == nil || store.selectionIDs.count != 1 || store.busy)
        }
        .labelStyle(ToolLabel())
        .buttonStyle(.plain)
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .fixedSize()
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity)
    }

    private func openProfile(_ feature: Feature) {
        guard case .polygon(let profile) = feature.operation else { return }
        draft = nil
        if let support = profile.support {
            store.loadFace(support) { triangles in
                faceTriangles = triangles
                polygonEditor = feature
            }
        } else {
            faceTriangles = []
            polygonEditor = feature
        }
    }

    @ViewBuilder private var sketchCommands: some View {
        if let selection, let section = selection.operation.section {
            let matches = store.project.features.enumerated().filter {
                $0.element.id != selection.id && $0.element.operation.section?.plane == section.plane
            }
            Menu("Transición · Loft") {
                ForEach(Array(matches), id: \.element.id) { index, target in
                    Button("→ \(index+1) · \(target.title)") {
                        draft = Feature(operation: .loft(selection.id,target.id,20))
                    }
                }
            }.disabled(matches.isEmpty)
        }
        Button("Trayectoria abierta…") {
            openProfile(Feature(operation: .polygon(PolygonSketch(openPath: true))))
        }
        if let selection, case .polygon(let path) = selection.operation, path.support == nil, path.openings.isEmpty {
            Button("Barrido circular · Sweep…") { draft = Feature(operation: .sweep(selection.id,1)) }
        }
        Button("Sobre cara seleccionada…", systemImage: "square.dashed") {
            if let body = bodySelection, let face = store.face {
                let support = SketchSupport(body: body.id,face: face+1)
                openProfile(Feature(operation: .polygon(PolygonSketch(support: support))))
            }
        }.disabled(store.face == nil || bodySelection == nil || store.selectionIDs.count != 1)
        if let selection, case .polygon(let profile) = selection.operation, !profile.isPath, profile.support == nil {
            Button("Revolución alrededor de V…") { draft = Feature(operation: .revolve(selection.id,360)) }
        }
        Button("Perfil libre…", systemImage: "point.topleft.down.to.point.bottomright.curvepath") {
            openProfile(Feature(operation: .polygon(PolygonSketch())))
        }
        Button("Rectángulo", systemImage: "rectangle") { draft = .init(operation: .sketch(.xy, false, 0, 0, 60, 40)) }
        Button("Elipse", systemImage: "oval") { draft = .init(operation: .ellipse(.xy,0,0,15,8)) }
        Button("Círculo", systemImage: "circle") { draft = .init(operation: .sketch(.xy, true, 0, 0, 10, 0)) }
    }
}

#if !FOXIUM_TEST
@MainActor
final class AppLifecycle: NSObject, NSApplicationDelegate {
    weak var workspace: Workspace?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let workspace else { return .terminateNow }
        guard !workspace.busy, workspace.confirmDiscard() else { return .terminateCancel }
        workspace.stopAgent()
        return .terminateNow
    }
}

@main
struct FoxiumApp: App {
    @StateObject private var workspace = Workspace()
    @NSApplicationDelegateAdaptor(AppLifecycle.self) private var lifecycle

    var body: some Scene {
        Window("Foxium", id: "main") {
            WorkspaceView(store: workspace)
                .onAppear { lifecycle.workspace = workspace }
        }
        .defaultSize(width: 1120, height: 730)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Nuevo") { workspace.new() }.keyboardShortcut("n")
                Button("Abrir…") { workspace.open() }.keyboardShortcut("o")
                Button("Abrir ejemplo de transmisión") { workspace.openTransmissionExample() }
                Button("Importar STEP…") { workspace.importSTEP() }
            }
            CommandGroup(replacing: .saveItem) {
                Button("Guardar") { workspace.save() }.keyboardShortcut("s")
                Button("Guardar como…") { workspace.save(asNew: true) }.keyboardShortcut("s", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Deshacer") { workspace.moveHistory(back: true) }.keyboardShortcut("z").disabled(!workspace.canUndo)
                Button("Rehacer") { workspace.moveHistory(back: false) }
                    .keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!workspace.canRedo)
            }
        }
    }
}
#endif

extension Workspace {
    func startAgent() {
        guard session == nil else { return }
        do {
            let newSession = try AgentSession(document: project.documentId, expires: now().addingTimeInterval(1800)) { [weak self] request in
                guard let self else { return AgentReply(error: "DOCUMENT_NOT_OPEN") }
                return await self.agentCall(request)
            }
            session = newSession
            let expiry = newSession.expires
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, expiry.timeIntervalSince(now()))) { [weak self, weak newSession] in
                if let newSession, self?.session === newSession { self?.stopAgent() }
            }
        } catch { issue = error.localizedDescription }
    }

    func stopAgent() {
        if let plan = pendingAgentPlan { finishPlan(plan, "revoked") }
        session?.stop()
        session = nil
    }

    private func finishPlan(_ id: UUID, _ status: String) {
        if let session, var plan = session.plans[id] {
            plan.status = status
            session.plans[id] = plan
            audit.append("\(Date()) \(id) rev=\(plan.revision) origin=mcp \(status)")
            Logger(subsystem: "local.foxium.cad", category: "mcp").notice(
                "plan=\(id.uuidString, privacy: .public) revision=\(plan.revision) result=\(status, privacy: .public)"
            )
            if audit.count > 100 { audit.removeFirst() }
        }
        if pendingAgentPlan == id {
            pendingAgentPlan = nil
            candidate = nil
            if preview != nil { preview = nil; meshRevision += 1 }
        }
    }

    func resolveAgent(approve: Bool) {
        guard let id = pendingAgentPlan, let session, let plan = session.plans[id] else { return }
        guard approve else { finishPlan(id, "discarded"); return }
        guard !busy else { return }
        guard now() < session.expires else { stopAgent(); return }
        guard plan.revision == revision, now() < plan.expires else {
            finishPlan(id, "expired")
            return
        }
        if let candidate, preview != nil {
            let changes = candidate.features.filter { feature in
                guard let old = project.features.first(where: { $0.id == feature.id }) else { return true }
                return old.agentView.parameters != feature.agentView.parameters
            }.map { feature in
                let values = feature.agentView.parameters.sorted { $0.key < $1.key }
                    .map { "\($0.key) = \($0.value)" }.joined(separator: ", ")
                return "\(feature.title) · \(values)"
            }
            let alert = NSAlert()
            alert.messageText = "¿Aplicar la propuesta MCP?"
            alert.informativeText = changes.joined(separator: "\n")
            alert.addButton(withTitle: "Aplicar")
            alert.addButton(withTitle: "Volver")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            commitLocallyApprovedPlan(id)
        } else if plan.tool == "propose_export" {
            let destination = exportDestination(stl: plan.format == "stl")
            commitLocallyApprovedPlan(id, destination: destination)
        }
    }

    func commitLocallyApprovedPlan(_ id: UUID, destination: URL? = nil) {
        guard let session, let plan = session.plans[id], pendingAgentPlan == id, !busy else { return }
        guard now() < session.expires else { stopAgent(); return }
        guard now() < plan.expires else { finishPlan(id, "expired"); return }
        guard revision == plan.revision else { finishPlan(id, "stale_revision"); return }
        if plan.tool == "propose_export", let body = plan.bodyId {
            guard let destination else { finishPlan(id, "discarded"); return }
            finishPlan(id, "exporting")
            export(to: destination, body: body, stl: plan.format == "stl") { [weak self] success in
                guard let self, self.session === session else { return }
                self.finishPlan(id, success ? "applied" : "error")
            }
            return
        }
        guard let candidate, let preview else { return }
        undo.append(project)
        if undo.count > 20 { undo.removeFirst() }
        redo.removeAll()
        finishPlan(id, "applied")
        install(candidate, preview, select: preview.last?.id)
        dirty = true
    }

    func agentCall(_ request: AgentRequest) async -> AgentReply {
        if let session, now() >= session.expires { stopAgent() }
        guard let session, session.token == request.token,
              session.document == project.documentId,
              request.documentId == project.documentId || (request.tool == "get_document_summary" && request.documentId == nil)
        else { return AgentReply(error: "NOT_AUTHORIZED") }
        guard session.calls < 20 else { return AgentReply(error: "LIMIT_EXCEEDED") }
        session.calls += 1
        if let id = pendingAgentPlan, let plan = session.plans[id], now() >= plan.expires {
            finishPlan(id, "expired")
        }

        switch request.tool {
        case "get_document_summary":
            return AgentReply(documentId: project.documentId, revision: revision, units: project.units,
                              bodyIds: bodies.map(\.id), features: project.features.map(\.agentView),
                              selectedBodyId: bodies.first { $0.id == selected }?.id,
                              faceNumber: face.map { $0 + 1 }, edgeNumber: edge)
        case "list_features":
            return AgentReply(features: project.features.map(\.agentView))
        case "get_measurements", "validate_geometry":
            guard let body = bodies.first(where: { $0.id == request.bodyId }) else {
                return AgentReply(error: "INVALID_ARGUMENT")
            }
            return AgentReply(units: "mm", measurements: [AgentMeasurement(body)])
        case "analyze_printability":
            guard let body = bodies.first(where: { $0.id == request.bodyId }),
                  let volume = request.buildVolumeMm, volume.count == 3,
                  volume.allSatisfy({ $0.isFinite && $0 > 0 && $0 <= 10000 }) else {
                return AgentReply(error: "INVALID_ARGUMENT")
            }
            let fits = (0..<3).allSatisfy { body.dimensions[$0] <= volume[$0] }
            let measuredRevision = revision
            let closed: Bool = await withCheckedContinuation { continuation in
                Kernel.queue.async { continuation.resume(returning: body.isClosedMesh()) }
            }
            guard self.session === session, now() < session.expires else { return AgentReply(error: "NOT_AUTHORIZED") }
            guard revision == measuredRevision else { return AgentReply(error: "STALE_REVISION") }
            return AgentReply(units: "mm", measurements: [AgentMeasurement(body)],
                              warnings: ["Envolvente en la orientación actual y cierre de la malla visual."],
                              meshClosed: closed, fitsBuildVolume: fits)
        case "get_plan_status", "discard_plan":
            guard let id = request.planId, let plan = session.plans[id] else { return AgentReply(error: "INVALID_ARGUMENT") }
            if request.tool == "discard_plan", pendingAgentPlan == id, !busy { finishPlan(id, "discarded") }
            return AgentReply(planId: id, status: session.plans[id]?.status ?? plan.status)
        case "propose_design", "propose_export":
            guard let key = request.requestId, !key.isEmpty, key.count <= 64,
                  let base = request.baseRevision else { return AgentReply(error: "INVALID_ARGUMENT") }
            let operations = request.operations ?? []
            let signature = operations
            if let repeated = session.plans.values.first(where: { $0.requestId == key }) {
                guard repeated.tool == request.tool, repeated.operations == signature,
                      repeated.revision == base, repeated.bodyId == request.bodyId, repeated.format == request.format else { return AgentReply(error: "REQUEST_CONFLICT") }
                return AgentReply(planId: repeated.id, status: repeated.status)
            }
            guard base == revision else { return AgentReply(error: "STALE_REVISION") }
            guard pendingAgentPlan == nil, !busy else { return AgentReply(error: "BUSY") }
            let id = UUID()
            let expiration = now().addingTimeInterval(120)
            if request.tool == "propose_design" {
                guard (1...15).contains(operations.count) else { return AgentReply(error: "LIMIT_EXCEEDED") }
                do {
                    let draft = try project.applying(operations)
                    busy = true
                    let result: Result<[Body], Error> = await withCheckedContinuation { continuation in
                        Kernel.queue.async { continuation.resume(returning: Result { try Kernel.bodies(draft) }) }
                    }
                    busy = false
                    guard self.session === session, revision == base, now() < session.expires, now() < expiration else {
                        return AgentReply(error: "STALE_OR_EXPIRED")
                    }
                    candidate = draft
                    preview = try result.get()
                    meshRevision += 1
                } catch {
                    candidate = nil
                    return AgentReply(error: "INVALID_GEOMETRY · \(error.localizedDescription)")
                }
            } else {
                guard operations.isEmpty, let body = request.bodyId, bodies.contains(where: { $0.id == body }),
                      let format = request.format, ["step", "stl"].contains(format) else {
                    return AgentReply(error: "INVALID_ARGUMENT")
                }
            }
            session.plans[id] = .init(id: id, requestId: key, revision: base, operations: signature,
                                      tool: request.tool, bodyId: request.bodyId, format: request.format, expires: expiration, status: "pending_approval")
            clearFeaturePreview()
            pendingAgentPlan = id
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, expiration.timeIntervalSince(now()))) { [weak self] in
                if self?.pendingAgentPlan == id { self?.finishPlan(id, "expired") }
            }
            return AgentReply(revision: revision, units: "mm", measurements: preview?.map(AgentMeasurement.init),
                              planId: id, status: "pending_approval")
        default:
            return AgentReply(error: "UNSUPPORTED_OPERATION")
        }
    }
}
