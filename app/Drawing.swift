import SwiftUI
import FoxiumEngine
import PDFKit
import UniformTypeIdentifiers

enum DrawingPaper: String, CaseIterable {
    case a4 = "A4", a3 = "A3", a2 = "A2", a1 = "A1", a0 = "A0"
    var size: (Double,Double) {
        switch self {
        case .a4: (297,210)
        case .a3: (420,297)
        case .a2: (594,420)
        case .a1: (841,594)
        case .a0: (1189,841)
        }
    }
}

struct TechnicalDrawing {
    let views: [[FXLine]]
    let circles: [[FXCircle]]
    let bounds: FXMeasure
    let sectionY: Double?
    static let names = ["Planta", "Alzado", "Perfil derecho", "Sección A–A"]

    func dxf(view: Int) -> Data {
        Self.dxf(lines:views[view],layer:view == 3 ? "SECCION" : "VISIBLES", circles:circles[view])
    }

    static func dxf(lines: [FXLine], layer: String, circles: [FXCircle] = []) -> Data {
        var file = "0\nSECTION\n2\nHEADER\n9\n$ACADVER\n1\nAC1015\n9\n$INSUNITS\n70\n4\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n"
        for line in lines where line.hidden == 0 {
            file += "0\nLINE\n100\nAcDbEntity\n8\n\(layer)\n100\nAcDbLine\n10\n\(line.x1)\n20\n\(line.y1)\n30\n0\n11\n\(line.x2)\n21\n\(line.y2)\n31\n0\n"
        }
        for circle in circles {
            file += "0\nCIRCLE\n100\nAcDbEntity\n8\n\(layer)\n100\nAcDbCircle\n10\n\(circle.x)\n20\n\(circle.y)\n30\n0\n40\n\(circle.radius)\n"
        }
        file += "0\nENDSEC\n0\nEOF\n"
        return Data(file.utf8)
    }

    // Pair diagonal scanline crossings across every loop so openings stay white.
    static func hatch(_ edges: [FXLine], spacing: Double, stroke: (CGPoint, CGPoint) -> Void) {
        var rows = [Int: [Double]]()
        for e in edges {
            let a = e.y1 - e.x1, b = e.y2 - e.x2
            guard a != b else { continue }
            for row in Int(ceil(min(a,b)/spacing))..<Int(ceil(max(a,b)/spacing)) {
                let t = (Double(row)*spacing - a)/(b-a)
                rows[row, default: []].append(e.x1 + t*(e.x2-e.x1))
            }
        }
        for (row, hits) in rows where hits.count.isMultiple(of: 2) {
            let xs = hits.sorted(), d = Double(row)*spacing
            for i in stride(from: 0, to: xs.count, by: 2) {
                stroke(CGPoint(x: xs[i], y: xs[i]+d), CGPoint(x: xs[i+1], y: xs[i+1]+d))
            }
        }
    }

    func pdf(title: String, paper: DrawingPaper = .a4, diameter: Int? = nil,
             tolerance: Double? = nil) throws -> Data {
        if let tolerance, !(0.0001...10000).contains(tolerance) {
            throw CADFailure.message("Usa una tolerancia entre 0.0001 y 10000 mm o deja el campo vacío.")
        }
        if let diameter, !circles[0].indices.contains(diameter) {
            throw CADFailure.message("Selecciona un círculo de la planta.")
        }
        let data = NSMutableData()
        let mm = 72.0/25.4
        let (width,height) = paper.size
        var page = CGRect(x: 0, y: 0, width: width*mm, height: height*mm)
        guard let sink = CGDataConsumer(data: data),
              let c = CGContext(consumer: sink, mediaBox: &page, nil) else {
            throw CADFailure.message("No se pudo crear el PDF.")
        }
        c.beginPDFPage(nil)
        c.setFillColor(gray: 1, alpha: 1)
        c.fill(page)
        c.setFillColor(gray: 0, alpha: 1)
        c.scaleBy(x: mm, y: mm)
        c.setStrokeColor(gray: 0.08, alpha: 1)
        func text(_ value: String, _ x: Double, _ y: Double, _ size: Double = 3, center: Bool = false) {
            let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: value, attributes: [.font: font]))
            let shift = center ? CTLineGetTypographicBounds(line,nil,nil,nil)/2 : 0
            c.textPosition = CGPoint(x: x-shift, y: y)
            CTLineDraw(line, c)
        }
        func line(_ x: Double, _ y: Double, _ u: Double, _ v: Double) {
            c.move(to: CGPoint(x:x,y:y))
            c.addLine(to: CGPoint(x:u,y:v))
            c.strokePath()
        }
        func number(_ n: Double) -> String {
            n.formatted(.number.locale(Locale(identifier:"en_US_POSIX")).grouping(.never).precision(.fractionLength(0...4)))
        }
        let (x,y,z) = bounds.min, (xx,yy,zz) = bounds.max
        let w = xx-x, d = yy-y, h = zz-z
        let cellWidth = (width-16)/2, cellHeight = (height-35)/2
        let fit = min((cellWidth-36)/max(w,d), (cellHeight-32)/max(d,h))
        let scales = [100.0,50,20,10,5,2,1,0.5,0.2,0.1,0.05,0.02,0.01,0.005,0.002,0.001]
        let scale = scales.first { $0 <= fit } ?? 1/ceil(1/fit)
        let ratio = scale >= 1 ? "\(number(scale)):1" : "1:\(number(1/scale))"
        c.setLineWidth(0.35)
        c.stroke(CGRect(x:8,y:8,width:width-16,height:height-16))
        line(8,27,width-8,27)
        line(134,8,134,27)
        line(234,8,234,27)
        text("FOXIUM   /   \(String(title.prefix(32)))", 12, 19, 4)
        text("Dimensiones generales   \(number(w)) × \(number(d)) × \(number(h)) mm",12,12)
        text("Proyección en tercer diedro",139,19)
        text("Escala \(ratio)   ·   Unidades mm",139,12)
        text("\(paper.rawValue)   /   Hoja 1 de 1",239,19)
        text("Imprimir al 100 %",239,12)

        func dimension(_ length: Double, at x: Double, _ y: Double, vertical: Bool = false) {
            c.saveGState()
            c.translateBy(x:x,y:y)
            if vertical { c.rotate(by:.pi/2) }
            c.setLineWidth(0.16)
            let half = length*scale/2
            line(-half,0,half,0)
            for a in [-half,half] {
                line(a,-7,a,1.5)
                line(a-0.8,-0.8,a+0.8,0.8)
            }
            let suffix = tolerance.map { " ± " + number($0) } ?? ""
            text(number(length) + suffix,0,1.5,center:true)
            c.restoreGState()
        }

        for (i, edges) in views.enumerated() {
            let cx = 8 + cellWidth * (i < 2 ? 0.5 : 1.5)
            let cy = 31 + cellHeight * (i == 0 || i == 3 ? 1.5 : 0.5)
            let u = cx - (i == 2 ? y+yy : x+xx)*scale/2
            let v = cy - (i == 0 ? y+yy : z+zz)*scale/2
            let label = i == 3 ? "Sección A–A   ·   Y = \(number(sectionY!)) mm" : Self.names[i]
            text(label, cx, cy-cellHeight/2+4, 3.5, center:true)
            c.saveGState()
            c.translateBy(x:u,y:v)
            c.scaleBy(x:scale,y:scale)
            if i == 3 {
                c.setLineWidth(0.13/scale)
                Self.hatch(edges, spacing: 3/scale) { a,b in
                    c.move(to:a)
                    c.addLine(to:b)
                }
                c.strokePath()
            }
            for hidden in [1,0] {
                c.setLineWidth((hidden == 1 ? 0.18 : 0.38)/scale)
                c.setLineDash(phase:0,lengths:hidden == 1 ? [2/scale,1/scale] : [])
                for e in edges where e.hidden == hidden {
                    c.move(to: CGPoint(x:e.x1,y:e.y1))
                    c.addLine(to: CGPoint(x:e.x2,y:e.y2))
                }
                c.strokePath()
            }
            for circle in circles[i] {
                let r = circle.radius
                c.strokeEllipse(in:CGRect(x:circle.x-r,y:circle.y-r,width:2*r,height:2*r))
            }
            c.restoreGState()
            if i == 0, let diameter {
                let circle = circles[i][diameter]
                let mx = u + circle.x*scale, my = v + circle.y*scale
                let r = circle.radius*scale
                let side = mx < cx ? 1.0 : -1.0
                let end = cx + side*cellWidth*0.26
                let top = cy + d*scale/2 + 5
                c.saveGState()
                c.setLineWidth(0.18)
                line(mx-r-1,my,mx+r+1,my)
                line(mx,my-r-1,mx,my+r+1)
                let angle = atan2(top-my,end-mx)
                let ax = mx + r*cos(angle), ay = my + r*sin(angle)
                line(ax,ay,end,top)
                for offset in [-0.23,0.23] {
                    line(ax,ay,ax+2*cos(angle+offset),ay+2*sin(angle+offset))
                }
                line(end-13,top,end+13,top)
                text("Ø" + number(2*circle.radius),end,top+1,center:true)
                c.restoreGState()
            }
            if i == 1 {
                dimension(w,at:cx,cy+h*scale/2+8)
                dimension(h,at:cx-w*scale/2-8,cy,vertical:true)
            }
            if i == 2 { dimension(d,at:cx,cy+h*scale/2+8) }
            if i == 0, let sectionY {
                let cut = v+sectionY*scale
                c.saveGState()
                c.setLineWidth(0.22)
                c.setLineDash(phase:0,lengths:[5,1,1,1])
                line(cx-w*scale/2-5,cut,cx+w*scale/2+5,cut)
                c.restoreGState()
                for side in [-1.0,1] {
                    text("A", cx+side*(w*scale/2+8), cut-1, center:true)
                }
            }
        }
        c.endPDFPage()
        c.closePDF()
        return data as Data
    }
}

private struct DrawingPreview: NSViewRepresentable {
    let document: PDFDocument
    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        return view
    }
    func updateNSView(_ view: PDFView, context: Context) {
        if view.document !== document { view.document = document }
    }
}

struct DrawingSheet: View {
    let project: Project
    let part: Body
    let title: String
    @Environment(\.dismiss) private var dismiss
    @State private var paper = DrawingPaper.a4
    @State private var section = true
    @State private var y = ""
    @State private var view = 0
    @State private var diameter = -1
    @State private var tolerance = ""
    @State private var geometry: TechnicalDrawing?
    @State private var renderID = UUID()
    @State private var result: (drawing: TechnicalDrawing, pdf: Data, document: PDFDocument)?
    @State private var busy = false
    @State private var issue: String?

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Plano técnico 2D").font(.headline)
                Spacer()
                Picker("Hoja",selection:$paper) {
                    ForEach(DrawingPaper.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.fixedSize()
                Toggle("Sección XZ", isOn: $section)
                Text("Y (mm)")
                TextField("Y",text:$y).frame(width:90).disabled(!section).onSubmit(generate)
                Button("Actualizar",action:generate)
            }.disabled(busy)
            HStack {
                Text("Cotas exteriores ± (mm)")
                TextField("Sin tolerancia",text:$tolerance).frame(width:110).onSubmit(render)
                Spacer()
                Picker("Diámetro en planta",selection:$diameter) {
                    Text("Sin cota").tag(-1)
                    if let geometry {
                        ForEach(geometry.circles[0].indices,id: \.self) { i in
                            let c = geometry.circles[0][i]
                            Text("Ø\((2*c.radius).formatted()) · X \(c.x.formatted()) Y \(c.y.formatted())").tag(i)
                        }
                    }
                }.frame(width:350).disabled(geometry?.circles[0].isEmpty != false)
            }.disabled(busy)
            if busy { ProgressView("Calculando vistas…").frame(maxWidth:.infinity,maxHeight:.infinity) }
            else if let result { DrawingPreview(document:result.document) }
            else { Spacer() }
            if let issue { Text(issue).foregroundStyle(.red) }
            HStack {
                Button("Cerrar") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Picker("DXF visible 1:1",selection:$view) {
                    ForEach(0..<(section ? 4 : 3),id:\.self) { Text(TechnicalDrawing.names[$0]).tag($0) }
                }.fixedSize()
                Button("Guardar DXF…") { save(pdf:false) }.disabled(result == nil)
                Button("Guardar PDF…") { save(pdf:true) }.disabled(result == nil).buttonStyle(.borderedProminent)
            }
        }
        .padding().frame(width:790,height:620)
        .onAppear {
            y = String((Double(part.minimum.y)+Double(part.maximum.y))/2)
            generate()
        }
        .onChange(of:y) { if !busy { renderID = UUID(); geometry = nil; result = nil; issue = nil } }
        .onChange(of:paper) { render() }
        .onChange(of:diameter) { render() }
        .onChange(of:tolerance) { render() }
        .onChange(of:section) {
            if !section && view == 3 { view = 0 }
            generate()
        }
    }

    private func generate() {
        guard !busy else { return }
        renderID = UUID()
        geometry = nil
        result = nil
        let offset = Double(y.replacingOccurrences(of:",",with:"."))
        guard !section || offset?.isFinite == true else { issue = "Introduce una Y válida en mm."; return }
        let cut = section ? offset : nil
        busy = true
        issue = nil
        Kernel.queue.async {
            let output = Result { try Kernel.drawing(project,body:part.id,sectionY:cut) }
            DispatchQueue.main.async {
                busy = false
                do {
                    geometry = try output.get()
                    render()
                } catch { issue = error.localizedDescription }
            }
        }
    }

    private func render() {
        guard let geometry else { return }
        result = nil
        let value = tolerance.trimmingCharacters(in:.whitespacesAndNewlines)
        let mm = value.isEmpty ? nil : (Double(value.replacingOccurrences(of:",",with:".")) ?? .nan)
        let id = UUID(), sheet = paper, selected = diameter
        renderID = id
        Kernel.queue.async {
            let bytes = Result {
                try geometry.pdf(title:title,paper:sheet,diameter:selected < 0 ? nil : selected,tolerance:mm)
            }
            DispatchQueue.main.async {
                guard id == renderID else { return }
                do {
                    let data = try bytes.get()
                    guard let document = PDFDocument(data:data) else { throw CADFailure.message("PDF ilegible.") }
                    result = (geometry,data,document)
                    issue = nil
                } catch { issue = error.localizedDescription }
            }
        }
    }

    private func save(pdf: Bool) {
        guard let result else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [pdf ? .pdf : UTType(filenameExtension:"dxf") ?? .data]
        panel.nameFieldStringValue = pdf ? "\(title).pdf" : "\(title)-\(TechnicalDrawing.names[view]).dxf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try (pdf ? result.pdf : result.drawing.dxf(view:view)).write(to:url,options:.atomic) }
        catch { issue = error.localizedDescription }
    }
}
