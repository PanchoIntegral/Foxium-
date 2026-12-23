import SwiftUI

struct BarAnalysisView: View {
    let title: String
    let material: PhysicalMaterial?
    private let prismatic: Bool
    @State private var bar: BarAnalysis
    @Environment(\.dismiss) private var dismiss

    // `material` is the effective material of the body, own or inherited.
    init(feature: Feature, material: PhysicalMaterial?) {
        title = feature.title
        self.material = material
        let bar = BarAnalysis(feature:feature,material:material)
        prismatic = bar.length != nil
        _bar = State(initialValue:bar)
    }

    private func format(_ x: Double) -> String {
        (abs(x) < 5e-10 ? 0 : x).formatted(.number.precision(.fractionLength(0...9)))
    }

    private func field(_ title: String, _ value: Binding<Double?>) -> some View {
        TextField(title,value:value,format:.number.precision(.significantDigits(1...15))).labelsHidden().frame(width:110)
    }

    // A field that commits while its load is being removed must not trap.
    private func load(_ load: BarLoad, _ key: WritableKeyPath<BarLoad,Double?>) -> Binding<Double?> {
        Binding(get:{ (bar.loads.first { $0.id == load.id } ?? load)[keyPath:key] },
                set:{ new in if let i = bar.loads.firstIndex(where: { $0.id == load.id }) { bar.loads[i][keyPath:key] = new } })
    }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Análisis de barra 1D · \(title)").font(.title2)
            Text(BarAnalysis.scope).font(.headline)
            HStack(alignment:.top,spacing:24) {
                VStack(alignment:.leading) {
                    LabeledContent("Longitud (mm)") { field("Longitud en mm",$bar.length) }
                    LabeledContent("Área (mm²)") { field("Área en mm²",$bar.area) }
                    LabeledContent("Elementos") {
                        TextField("Elementos",value:$bar.elements,format:.number).labelsHidden().frame(width:110)
                    }
                    LabeledContent("Módulo de Young (GPa)") { Text(bar.youngGPa.map(format) ?? "—") }
                    LabeledContent("Material") { Text(material?.name ?? "Sin material") }
                }.frame(width:290)
                VStack(alignment:.leading) {
                    Toggle("Apoyo fijo en el inicio (0 mm)",isOn:$bar.fixedStart)
                    Toggle("Apoyo fijo en el final",isOn:$bar.fixedEnd)
                    HStack {
                        Text("Cargas en nodos")
                        Button("Añadir carga",systemImage:"plus") { bar.loads.append(BarLoad(position:bar.length,force:0)) }
                    }
                    ScrollView {
                        ForEach(bar.loads) { item in
                            HStack {
                                Text("Posición (mm)")
                                field("Posición de la carga en mm",load(item,\.position))
                                Text("Fuerza (N)")
                                field("Fuerza en N",load(item,\.force))
                                Button("Quitar carga",systemImage:"minus.circle") { bar.loads.removeAll { $0.id == item.id } }
                                    .labelStyle(.iconOnly)
                            }
                        }
                    }.frame(height:80)
                }
            }
            Text((prismatic ? "Longitud y área tomadas de la pieza a lo largo de Z. " : "Esta pieza no es una caja o un cilindro sin modificar: introduce su longitud y su área. ")
                 + "Fuerza positiva hacia el final de la barra. Tensión positiva en tracción. Pulsa Intro para aplicar un valor.").font(.caption)
            switch Result(catching:{ (fem:try bar.solve(),exact:try bar.reference()) }) {
            case .success(let (fem,exact)):
                HStack {
                    Table(fem.nodes) {
                        TableColumn("Posición (mm)") { Text(format($0.position)) }
                        TableColumn("Despl. FEM (mm)") { Text(format($0.displacement)) }
                        TableColumn("Analítico (mm)") { Text(format(exact.nodes[$0.id].displacement)) }
                        TableColumn("Reacción FEM (N)") { Text($0.reaction.map(format) ?? "—") }
                        TableColumn("Analítica (N)") { Text(exact.nodes[$0.id].reaction.map(format) ?? "—") }
                    }
                    Table(fem.elements) {
                        TableColumn("Elemento") { Text("\($0.id+1)") }
                        TableColumn("Tens. FEM (MPa)") { Text(format($0.stress)) }
                        TableColumn("Analítica (MPa)") { Text(format(exact.elements[$0.id].stress)) }
                    }.frame(width:340)
                }
            case .failure(let error):
                Text(error.localizedDescription).foregroundStyle(.red).frame(maxWidth:.infinity,maxHeight:.infinity)
            }
            Text(BarAnalysis.hypotheses).font(.caption)
            Button("Cerrar") { dismiss() }.keyboardShortcut(.cancelAction)
        }.padding().frame(width:960,height:600)
    }
}
