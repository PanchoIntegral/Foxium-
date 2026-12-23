import SwiftUI
import FoxiumEngine
import UniformTypeIdentifiers

struct SheetBend: Codable, Equatable {
    var a = 40.0, b = 20.0, width = 30.0, thickness = 2.0, radius = 3.0, k = 0.4
    var angle: Double?
    var degrees: Double { angle ?? 90 }
    private var radians: Double { degrees * .pi/180 }
    var allowance: Double { radians * (radius + k*thickness) }
    var flatLength: Double { a + b + allowance }

    func profile() throws -> PolygonSketch {
        let outer = radius + thickness
        guard [a,b,width,thickness,radius].allSatisfy({ (0.001...10000).contains($0) }),
              (0...1).contains(k), max(a,b)+outer <= 10000 else {
            throw CADFailure.message("Revisa las dimensiones de chapa y el factor K entre 0 y 1.")
        }
        guard (1...179).contains(degrees), 2*radius*sin(radians/2) >= 0.001 else {
            throw CADFailure.message("Usa un giro de 1° a 179° y un radio suficiente para el arco.")
        }
        let center = SIMD2(a,outer)
        let radial = SIMD2(sin(radians),-cos(radians))
        let tangent = SIMD2(cos(radians),sin(radians))
        let outside = center + outer*radial, inside = center + radius*radial
        let profile = PolygonSketch(vertices: [
            SketchVertex(position:[0,0]), SketchVertex(position:[a,0],arcDegrees:degrees),
            SketchVertex(position:outside), SketchVertex(position:outside + b*tangent),
            SketchVertex(position:inside + b*tangent), SketchVertex(position:inside,arcDegrees:-degrees),
            SketchVertex(position:[a,thickness]), SketchVertex(position:[0,thickness])
        ])
        guard profile.vertices.allSatisfy({ abs($0.position.x) <= 10000 && abs($0.position.y) <= 10000 }) else {
            throw CADFailure.message("El pliegue excede el límite de coordenadas.")
        }
        return profile
    }

    func flatDXF() throws -> Data {
        _ = try profile()
        let l = flatLength, w = width
        return TechnicalDrawing.dxf(lines:[
            FXLine(x1:0,y1:0,x2:l,y2:0,hidden:0), FXLine(x1:l,y1:0,x2:l,y2:w,hidden:0),
            FXLine(x1:l,y1:w,x2:0,y2:w,hidden:0), FXLine(x1:0,y1:w,x2:0,y2:0,hidden:0)
        ],layer:"CORTE")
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

    func csv(density: Double) -> Data {
        var rows = ["Posición,Operación,ID,Cantidad,Acabado,X_mm,Y_mm,Z_mm,Volumen_mm3,Densidad_g_cm3,Masa_g"]
        for (i,part) in parts.enumerated() {
            let d = part.dimensions
            let values = [d.x,d.y,d.z,part.volume,density,part.volume*density/1000]
            rows.append("\(i+1),\(name(part)),\(part.id),1,\(part.finish.rawValue)," +
                        values.map { String($0) }.joined(separator:","))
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

struct PartsSheet: View {
    let report: PartsReport
    @Environment(\.dismiss) private var dismiss
    @State private var density = "7.85"
    @State private var force = "1000"
    @State private var modulus = "200"
    @State private var issue: String?

    private func value(_ s: String) -> Double { Double(s.replacingOccurrences(of:",",with:".")) ?? .nan }
    private func format(_ x: Double) -> String { x.formatted(.number.precision(.fractionLength(0...6))) }

    var body: some View {
        let rho = value(density)
        let valid = rho > 0 && (report.volume*rho).isFinite
        let center = report.centroid
        VStack(alignment:.leading,spacing:12) {
            Text("Lista de componentes · \(report.parts.count)").font(.title2)
            Table(report.parts) {
                TableColumn("Operación") { Text(report.name($0)) }
                TableColumn("Acabado") { Text($0.finish.rawValue) }
                TableColumn("Volumen (mm³)") { Text(format($0.volume)) }
                TableColumn("Masa (g)") { Text(valid ? format($0.volume*rho/1000) : "—") }
            }
            HStack {
                Text("Densidad uniforme (g/cm³)")
                TextField("Densidad",text:$density).frame(width:85)
                Spacer()
                Text(valid ? "Masa total · \(format(report.volume*rho/1000)) g" : "Densidad inválida")
            }
            Text("Centro de volumen XYZ (mm) · \(format(center.x)), \(format(center.y)), \(format(center.z))")
            Text("Con densidad uniforme coincide con el centro de masa. Se suma cada cuerpo completo, incluso si hay solapamientos. El acabado es visual.").font(.caption)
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
                }.disabled(!valid)
            }
        }.padding().frame(width:670,height:510)
    }
}
