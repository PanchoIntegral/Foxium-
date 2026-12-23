import SwiftUI
import simd

struct ToolpathPreview: View {
    let bend: SheetBend
    @Environment(\.dismiss) private var dismiss
    @State private var diameter = 6.0
    @State private var depth: Double
    @State private var feed = 600.0
    @State private var retract = 5.0

    init(bend: SheetBend) {
        self.bend = bend
        _depth = State(initialValue:bend.thickness)
    }

    private func field(_ title: String, _ value: Binding<Double>) -> some View {
        LabeledContent(title) { TextField(title,value:value,format:.number).labelsHidden().frame(width:72) }
    }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Label("Simulación de fresado exterior",systemImage:"scribble.variable").font(.headline)
                Spacer()
                Button("Cerrar") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack {
                field("Fresa Ø (mm)",$diameter)
                field("Profundidad (mm)",$depth)
                field("Avance (mm/min)",$feed)
                field("Retirada Z (mm)",$retract)
            }
            Text("Z 0 es la cara superior de la chapa. La retirada se mide por encima y la profundidad por debajo.")
                .font(.caption).foregroundStyle(.secondary)
            switch Result(catching:{
                let contour = try bend.flatOutline()
                return (contour,try Toolpath(contour:contour,closed:true,diameter:diameter,depth:depth,feed:feed,retract:retract))
            }) {
            case .success(let (contour,path)): result(contour,path)
            case .failure(let error):
                Text(error.localizedDescription).foregroundStyle(.red).frame(maxWidth:.infinity,maxHeight:.infinity)
            }
            Label("Solo simulación local. Faltan el posprocesador de máquina y la validación física: no la uses para mecanizar.",
                  systemImage:"exclamationmark.triangle").font(.callout)
        }.padding(18).frame(minWidth:790,idealWidth:890,minHeight:520,idealHeight:620)
    }

    @ViewBuilder
    private func result(_ contour: [SIMD2<Double>], _ path: Toolpath) -> some View {
        Canvas { context, size in draw(contour,path,&context,size) }
            .accessibilityLabel("Recorrido exterior de la fresa alrededor del desarrollo, en planta")
        HStack(spacing:16) {
            Label("Pieza",systemImage:"square.fill").foregroundStyle(.secondary)
            Label("Corte, centro de fresa",systemImage:"line.diagonal").foregroundStyle(.orange)
            Label("Desplazamiento en vacío",systemImage:"line.horizontal.3").foregroundStyle(.blue)
            Text("La banda naranja es el material que barre la fresa.").foregroundStyle(.secondary)
        }.font(.caption)
        Text("Secuencia: aproximación en vacío a Z \(retract.formatted()) → bajada a Z \((-depth).formatted()) → corte cerrado en una pasada → retirada a Z \(retract.formatted()) mm")
        Text("Longitud de corte: \(path.cutLength.formatted(.number.precision(.fractionLength(0...2)))) mm, sin bajada ni retirada")
        Text("Tiempo estimado: \((path.feedMinutes*60).formatted(.number.precision(.fractionLength(0...1)))) s. Incluye bajada, corte y retirada al avance indicado. Excluye la aproximación en vacío y las aceleraciones.")
            .fixedSize(horizontal:false,vertical:true)
    }

    private func draw(_ contour: [SIMD2<Double>], _ path: Toolpath, _ context: inout GraphicsContext, _ size: CGSize) {
        func trace(_ kind: ToolMove.Kind) -> Path {
            Path { line in
                for move in path.moves where move.kind == kind {
                    if line.isEmpty { line.move(to:CGPoint(x:move.start.x,y:move.start.y)) }
                    if let arc = move.arc {
                        line.addRelativeArc(center:CGPoint(x:arc.center.x,y:arc.center.y),radius:diameter/2,
                            startAngle:.radians(atan2(move.start.y-arc.center.y,move.start.x-arc.center.x)),delta:.radians(arc.sweep))
                    } else { line.addLine(to:CGPoint(x:move.end.x,y:move.end.y)) }
                }
            }
        }
        let cut = trace(.cut), box = cut.boundingRect.insetBy(dx:-diameter/2,dy:-diameter/2)
        let scale = min((size.width-16)/box.width,(size.height-16)/box.height)
        guard scale > 0 else { return }
        let view = CGAffineTransform(translationX:size.width/2,y:size.height/2).scaledBy(x:scale,y:-scale)
            .translatedBy(x:-box.midX,y:-box.midY)
        let part = Path { $0.addLines(contour.map { CGPoint(x:$0.x,y:$0.y) }); $0.closeSubpath() }.applying(view)
        context.fill(part,with:.color(.secondary.opacity(0.35)))
        context.stroke(cut.applying(view),with:.color(.orange.opacity(0.25)),lineWidth:diameter*scale)
        context.stroke(cut.applying(view),with:.color(.orange),lineWidth:1.5)
        context.stroke(trace(.travel).applying(view),with:.color(.blue),style:StrokeStyle(lineWidth:2,dash:[5,3]))
    }
}
