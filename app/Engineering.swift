import SwiftUI
import FoxiumEngine
import UniformTypeIdentifiers
import simd

// One bend and the straight span after it.
struct SheetFold: Codable, Equatable {
    var length = 30.0, degrees = 90.0, radius = 3.0, k = 0.4
    var down = false
    var radians: Double { degrees * .pi/180 }
    func allowance(_ thickness: Double) -> Double { radians * (radius + k*thickness) }
}

struct SheetBend: Codable, Equatable {
    var a = 40.0, b = 20.0, width = 30.0, thickness = 2.0, radius = 3.0, k = 0.4
    var angle: Double?
    var down: Bool?
    var second: SheetFold?
    var degrees: Double { angle ?? 90 }
    var folds: [SheetFold] {
        [SheetFold(length:b,degrees:degrees,radius:radius,k:k,down:down ?? false)] + (second.map { [$0] } ?? [])
    }
    var allowance: Double { folds[0].allowance(thickness) }
    var flatLength: Double { folds.reduce(a) { $0 + $1.length + $1.allowance(thickness) } }
    // Middle of each bend zone, measured on the flat sheet from the start of span A.
    var foldCenters: [Double] {
        var start = a
        return folds.map { fold in
            defer { start += fold.allowance(thickness) + fold.length }
            return start + fold.allowance(thickness)/2
        }
    }

    func profile() throws -> PolygonSketch {
        var straight = a, heading = 0.0
        var bottom = SIMD2(0.0,0.0), top = SIMD2(0,thickness)
        var lower = [SketchVertex(position:bottom)], upper = [SketchVertex(position:top)]
        for fold in folds {
            let outer = fold.radius + thickness
            guard [straight,fold.length,width,thickness,fold.radius].allSatisfy({ (0.001...10000).contains($0) }),
                  (0...1).contains(fold.k), max(straight,fold.length)+outer <= 10000 else {
                throw CADFailure.message("Revisa las dimensiones de chapa y el factor K entre 0 y 1.")
            }
            guard (1...179).contains(fold.degrees), 2*fold.radius*sin(fold.radians/2) >= 0.001 else {
                throw CADFailure.message("Usa un giro de 1° a 179° y un radio suficiente para el arco.")
            }
            let along = SIMD2(cos(heading),sin(heading))
            bottom += straight*along
            top += straight*along
            // Signed distances from each face to the bend center, along the sheet normal.
            let low = fold.down ? -fold.radius : outer, high = fold.down ? -outer : fold.radius
            let turn = fold.down ? -fold.degrees : fold.degrees
            let center = bottom + low*SIMD2(-along.y,along.x)
            heading += fold.down ? -fold.radians : fold.radians
            let radial = SIMD2(sin(heading),-cos(heading))
            lower.append(SketchVertex(position:bottom,arcDegrees:turn))
            upper.append(SketchVertex(position:top))
            bottom = center + low*radial
            top = center + high*radial
            lower.append(SketchVertex(position:bottom))
            upper.append(SketchVertex(position:top,arcDegrees:-turn))
            straight = fold.length
        }
        let end = straight*SIMD2(cos(heading),sin(heading))
        lower.append(SketchVertex(position:bottom + end))
        upper.append(SketchVertex(position:top + end))
        let profile = PolygonSketch(vertices:lower + upper.reversed())
        guard profile.vertices.allSatisfy({ abs($0.position.x) <= 10000 && abs($0.position.y) <= 10000 }) else {
            throw CADFailure.message("El pliegue excede el límite de coordenadas.")
        }
        // A single bend up to 179° cannot reach itself.
        if second != nil {
            let edges = profile.vertices.indices.map { ProfileEdge(profile,$0) }
            for i in edges.indices {
                for j in edges.indices.dropFirst(i+2) where profile.next(j) != i && edges[i].touches(edges[j]) {
                    throw CADFailure.message("Los tramos de chapa se cruzan o se tocan. Cambia longitudes, giros o sentidos.")
                }
            }
        }
        return profile
    }

    // Cutting perimeter in mm, counterclockwise. The last point joins the first.
    func flatOutline() throws -> [SIMD2<Double>] {
        _ = try profile()
        let l = flatLength
        return [[0,0],[l,0],[l,width],[0,width]]
    }

    func flatDXF() throws -> Data {
        let points = try flatOutline()
        return TechnicalDrawing.dxf(lines:zip(points,points.dropFirst() + points.prefix(1)).map { p,q in
            FXLine(x1:p.x,y1:p.y,x2:q.x,y2:q.y,hidden:0)
        },layer:"CORTE")
    }
}

// Straight or circular side (under 180°) of a profile.
private struct ProfileEdge {
    let a, b: SIMD2<Double>
    var arc: (center: SIMD2<Double>, radius: Double, middle: SIMD2<Double>, half: Double)?

    init(_ profile: PolygonSketch, _ i: Int) {
        a = profile.vertices[i].position
        b = profile.vertices[profile.next(i)].position
        guard let degrees = profile.vertices[i].arcDegrees else { return }
        let half = degrees * .pi/360, chord = length(b-a)
        let left = SIMD2(a.y-b.y,b.x-a.x)/chord
        arc = ((a+b)/2 + left*(chord/2/tan(half)), chord/2/sin(abs(half)), half > 0 ? -left : left, abs(half))
    }

    func closest(_ p: SIMD2<Double>) -> SIMD2<Double> {
        guard let arc else { return a + (b-a)*min(max(dot(p-a,b-a)/length_squared(b-a),0),1) }
        let v = p - arc.center
        if dot(v,arc.middle) > length(v)*cos(arc.half) { return arc.center + normalize(v)*arc.radius }
        return length(p-a) < length(p-b) ? a : b
    }

    // The nearest points are always at an end, at a crossing or on the common normal.
    func touches(_ other: ProfileEdge) -> Bool {
        var candidates = [a,b,other.a,other.b]
        func cross(_ u: SIMD2<Double>, _ v: SIMD2<Double>) -> Double { u.x*v.y - u.y*v.x }
        // Crossings with a circle, or the point of the line closest to it.
        func add(_ foot: SIMD2<Double>, _ along: SIMD2<Double>, _ squared: Double) {
            let reach = along*max(squared,0).squareRoot()
            candidates += [foot+reach,foot-reach]
        }
        if let arc, let second = other.arc {
            let delta = second.center - arc.center, gap = length(delta)
            if gap > 0 {
                let u = delta/gap, x = (gap*gap + arc.radius*arc.radius - second.radius*second.radius)/(2*gap)
                add(arc.center + x*u,[-u.y,u.x],arc.radius*arc.radius - x*x)
            }
        } else if let circle = arc ?? other.arc {
            let line = arc == nil ? self : other
            let u = normalize(line.b-line.a)
            let foot = line.a + u*dot(circle.center-line.a,u)
            add(foot,u,circle.radius*circle.radius - length_squared(circle.center-foot))
        } else {
            let u = b-a, v = other.b-other.a, d = cross(u,v)
            if d != 0 { candidates.append(a + u*(cross(other.a-a,v)/d)) }
        }
        return candidates.contains {
            let p = closest($0)
            return length(p-other.closest(p)) < 1e-6
        }
    }
}

struct SheetBendEditor: View {
    @Binding var bend: SheetBend

    private func field(_ title: String, _ value: Binding<Double>) -> some View {
        LabeledContent(title) { TextField(title,value:value,format:.number).labelsHidden().frame(width:72) }
    }

    private func direction(_ down: Binding<Bool>) -> some View {
        Picker("Sentido",selection:down) {
            Text("Arriba").tag(false)
            Text("Abajo").tag(true)
        }.pickerStyle(.segmented)
    }

    var body: some View {
        Text("Tramos rectos hasta las tangencias, en mm.").font(.caption)
        field("Tramo A",$bend.a)
        field("Tramo B",$bend.b)
        field("Ancho",$bend.width)
        field("Espesor",$bend.thickness)
        field("Radio interior",$bend.radius)
        field("Giro (°)",Binding(get:{ bend.degrees },set:{ bend.angle = $0 }))
        Text("Giro desde la chapa plana · 1° a 179°").font(.caption)
        direction(Binding(get:{ bend.down ?? false },set:{ bend.down = $0 }))
        field("Factor K",$bend.k)
        Toggle("Segundo pliegue",isOn:Binding(get:{ bend.second != nil },set:{ bend.second = $0 ? SheetFold() : nil }))
        if let current = bend.second {
            // A field that commits while being removed must neither trap nor bring the bend back.
            let second = Binding(get:{ bend.second ?? current },set:{ if bend.second != nil { bend.second = $0 } })
            field("Tramo C",second.length)
            field("Radio interior 2",second.radius)
            field("Giro 2 (°)",second.degrees)
            direction(second.down)
            field("Factor K 2",second.k)
        }
        switch Result(catching:{ try bend.profile() }) {
        case .success:
            Text("Desarrollo · \(bend.flatLength.formatted()) × \(bend.width.formatted()) mm")
            Text("Centro de pliegue a \(bend.foldCenters.map { $0.formatted() + " mm" }.joined(separator:" y ")) desde A. Verifica K con tu proceso.").font(.caption)
        case .failure(let error):
            Text(error.localizedDescription).font(.caption).foregroundStyle(.red)
        }
    }
}

struct PartsReport: Identifiable {
    let id = UUID()
    let project: Project
    let parts: [Body]

    func name(_ part: Body) -> String {
        project.features.first { $0.id == part.id }?.title ?? "Cuerpo"
    }

    var volume: Double { parts.reduce(0) { $0 + $1.volume } }
    var centroid: SIMD3<Double> {
        parts.reduce(SIMD3<Double>.zero) { $0 + $1.centroid * $1.volume } / volume
    }

    var needsEstimate: Bool { parts.contains { $0.material == nil } }

    // The only g/cm³ × mm³ to g conversion. Parts without material use the uniform estimate.
    func mass(_ part: Body, uniform: Double) -> Double {
        part.volume * (part.material?.density ?? uniform) / 1000
    }

    func totals(uniform: Double) -> (mass: Double, center: SIMD3<Double>)? {
        guard !needsEstimate || uniform > 0 else { return nil }
        let mass = parts.reduce(0) { $0 + self.mass($1,uniform:uniform) }
        guard mass.isFinite, mass > 0 else { return nil }
        return (mass, parts.reduce(SIMD3<Double>.zero) { $0 + $1.centroid * (self.mass($1,uniform:uniform)/mass) })
    }

    func csv(density: Double) -> Data {
        func quoted(_ text: String) -> String {
            "\"" + text.replacingOccurrences(of:"\"",with:"\"\"",options:.literal) + "\""
        }
        var rows = ["Posición,Operación,ID,Cantidad,Acabado,X_mm,Y_mm,Z_mm,Volumen_mm3,Densidad_g_cm3,Masa_g,Material,Origen_densidad"]
        for (i,part) in parts.enumerated() {
            let d = part.dimensions
            let values = [d.x,d.y,d.z,part.volume,part.material?.density ?? density,mass(part,uniform:density)]
            rows.append("\(i+1),\(quoted(name(part))),\(part.id),1,\(part.finish.rawValue)," +
                        values.map { String($0) }.joined(separator:",") +
                        ",\(quoted(part.material?.name ?? "")),\(part.material == nil ? "Estimación uniforme" : "Material")")
        }
        return Data((rows.joined(separator:"\r\n")+"\r\n").utf8)
    }

    // Uniform tension along Z on an unmodified prismatic bar.
    func tension(_ id: UUID, force: Double, modulusGPa: Double) -> (stress: Double, extensionMM: Double)? {
        guard let feature = project.features.first(where: { $0.id == id }),
              force.isFinite, force >= 0, modulusGPa.isFinite, modulusGPa > 0 else { return nil }
        let area: Double, height: Double
        switch feature.operation {
        case .box(let x,let y,let z): area = x*y; height = z
        case .cylinder(let r,let h): area = .pi*r*r; height = h
        default: return nil
        }
        let stress = force/area, delta = stress/modulusGPa/1000*height
        guard stress.isFinite, delta.isFinite else { return nil }
        return (stress,delta)
    }
}

private func value(_ s: String) -> Double { Double(s.replacingOccurrences(of:",",with:".")) ?? .nan }

struct MaterialEditor: View {
    let feature: Feature
    let apply: (Feature) -> Void
    private let current: PhysicalMaterial?
    @State private var name: String
    @State private var density: String
    @State private var modulus: String
    @State private var issue: String?

    // `current` is the effective material of the body, own or inherited.
    init(feature: Feature, current: PhysicalMaterial?, apply: @escaping (Feature) -> Void) {
        self.feature = feature
        self.current = current
        self.apply = apply
        _name = State(initialValue:current?.name ?? "")
        _density = State(initialValue:current.map { String($0.density) } ?? "")
        _modulus = State(initialValue:current?.youngModulus.map { String($0) } ?? "")
    }

    private func assign(_ material: PhysicalMaterial?) {
        do {
            try material?.validate()
            issue = nil
            var next = feature
            next.material = material
            apply(next)
        } catch { issue = error.localizedDescription }
    }

    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            Text("Material físico").font(.headline)
            Text(current == nil ? "Sin material. La masa se estima con densidad uniforme."
                 : feature.material == nil ? "Heredado de una operación anterior." : "Asignado a esta pieza.")
                .font(.caption).foregroundStyle(.secondary)
            LabeledContent("Nombre") { TextField("Nombre del material",text:$name).labelsHidden() }
            LabeledContent("Densidad (g/cm³)") { TextField("Densidad",text:$density).labelsHidden().frame(width:72) }
            LabeledContent("Young (GPa)") {
                TextField("Módulo de Young",text:$modulus,prompt:Text("Opcional")).labelsHidden().frame(width:72)
            }
            HStack {
                Button("Asignar material") {
                    assign(PhysicalMaterial(name:name,density:value(density),
                                            youngModulus:modulus.isEmpty ? nil : value(modulus)))
                }
                if feature.material != nil { Button("Quitar") { assign(nil) } }
            }
            if let issue { Text(issue).font(.caption).foregroundStyle(.red) }
            Text("Las copias sin material propio también cambian. El acabado es independiente.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct PartsSheet: View {
    let report: PartsReport
    @Environment(\.dismiss) private var dismiss
    @State private var density = "7.85"
    @State private var force = "1000"
    @State private var modulus: String
    @State private var issue: String?

    init(report: PartsReport) {
        self.report = report
        _modulus = State(initialValue:report.parts.first?.material?.youngModulus.map { String($0) } ?? "200")
    }

    private func format(_ x: Double) -> String { x.formatted(.number.precision(.fractionLength(0...6))) }

    var body: some View {
        let rho = value(density)
        let totals = report.totals(uniform:rho)
        let center = report.centroid
        VStack(alignment:.leading,spacing:12) {
            Text("Lista de componentes · \(report.parts.count)").font(.title2)
            Table(report.parts) {
                TableColumn("Operación") { Text(report.name($0)) }
                TableColumn("Acabado") { Text($0.finish.rawValue) }
                TableColumn("Volumen (mm³)") { Text(format($0.volume)) }
                TableColumn("Material") { Text($0.material?.name ?? "Sin material") }
                TableColumn("Densidad (g/cm³)") { part in
                    Text(part.material.map { format($0.density) } ?? (totals == nil ? "—" : "≈ \(format(rho))"))
                }
                TableColumn("Masa (g)") { part in
                    Text(totals == nil ? "—" : (part.material == nil ? "≈ " : "") + format(report.mass(part,uniform:rho)))
                }
            }
            HStack {
                if report.needsEstimate {
                    Text("Densidad uniforme estimada (g/cm³)")
                    TextField("Densidad",text:$density).frame(width:85)
                }
                Spacer()
                Text(totals.map { "Masa total\(report.needsEstimate ? " estimada" : "") · \(format($0.mass)) g" } ?? "Densidad inválida")
            }
            Text("Centro de volumen XYZ (mm) · \(format(center.x)), \(format(center.y)), \(format(center.z))")
            if let mass = totals?.center {
                Text("Centro de masa\(report.needsEstimate ? " estimado" : "") XYZ (mm) · \(format(mass.x)), \(format(mass.y)), \(format(mass.z))")
            }
            Text((report.needsEstimate ? "≈ indica una pieza sin material, calculada con la densidad uniforme. " : "") +
                 "Se suma cada cuerpo completo, incluso si hay solapamientos. El acabado es visual.").font(.caption)
            if report.parts.count == 1, let part = report.parts.first,
               report.tension(part.id,force:0,modulusGPa:1) != nil {
                Divider()
                Text("Tracción uniforme en Z · modelo elástico lineal").font(.headline)
                HStack {
                    Text("Fuerza (N)")
                    TextField("Fuerza",text:$force).frame(width:90)
                    Text("Módulo de Young (GPa)")
                    TextField("Módulo",text:$modulus).frame(width:90)
                }
                if let load = report.tension(part.id,force:value(force),modulusGPa:value(modulus)) {
                    Text("Tensión · \(format(load.stress)) MPa     Alargamiento · \(format(load.extensionMM)) mm")
                } else { Text("Usa una fuerza no negativa y un módulo positivo.") }
                Text("Estimación para pequeñas deformaciones. No evalúa fallo ni concentraciones de tensión.").font(.caption)
            }
            if let issue { Text(issue).foregroundStyle(.red) }
            HStack {
                Button("Cerrar") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Exportar lista CSV…") {
                    let panel = NSSavePanel()
                    panel.allowedContentTypes = [.commaSeparatedText]
                    panel.nameFieldStringValue = "Componentes.csv"
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    do { try report.csv(density:rho).write(to:url,options:.atomic) }
                    catch { issue = error.localizedDescription }
                }.disabled(totals == nil)
            }
        }.padding().frame(width:820,height:540)
    }
}
