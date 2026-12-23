import FoundationModels
import SwiftUI

@Generable
enum PartRequest {
    case box
    case cylinder
    case hole
    case unsupported
}

@Generable
struct PartProposal {
    var kind: PartRequest
    var widthMm: Double?
    var lengthMm: Double?
    var heightMm: Double?
    var diameterMm: Double?
    var xMm: Double?
    var yMm: Double?

    static func request(_ prompt: String) async throws -> PartProposal {
        let session = LanguageModelSession(instructions: """
                Interpreta una sola operación de CAD. Caja = box (ancho, largo, altura en ese orden),
                cilindro = cylinder (diámetro y altura), agujero pasante XY = hole (diámetro, X e Y absolutas).
                Convierte a mm. Si falta una medida deja su campo ausente. Nunca inventes dimensiones.
                Si se solicitan varias operaciones, ediciones u otra geometría usa unsupported.
                """)
        return try await session.respond(to: prompt, generating: PartProposal.self).content
    }

    func feature(body: UUID?) throws -> Feature {
        func required(_ mm: Double?, _ name: String, coordinate: Bool = false) throws -> Double {
            guard let mm, mm.isFinite, (coordinate ? -10000.0...10000.0 : 0.001...10000.0).contains(mm)
            else { throw CADFailure.message("Indica un valor válido para \(name) en milímetros.") }
            return mm
        }
        switch kind {
        case .box:
            return try Feature(operation: .box(required(widthMm,"el ancho"),required(lengthMm,"el largo"),
                                               required(heightMm,"la altura")))
        case .cylinder:
            return try Feature(operation: .cylinder(required(diameterMm,"el diámetro")/2,required(heightMm,"la altura")))
        case .hole:
            guard let body else { throw CADFailure.message("Selecciona un cuerpo antes de pedir una perforación.") }
            return try Feature(operation: .hole(body,.xy,required(xMm,"X",coordinate: true),
                                                required(yMm,"Y",coordinate: true),required(diameterMm,"el diámetro")))
        case .unsupported:
            throw CADFailure.message("Pide una sola caja, un cilindro o una perforación pasante en XY.")
        }
    }
}

struct AssistantSheet: View {
    let bodyID: UUID?
    let propose: (Feature) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var prompt = ""
    @State private var generating = false
    @State private var issue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Asistente local", systemImage: "sparkles").font(.headline)
            Text("Crea una caja, un cilindro o una perforación pasante en XY sobre el cuerpo seleccionado. Revisa las medidas en el inspector antes de aplicar.")
            if SystemLanguageModel.default.isAvailable {
                TextField("Ej. Caja de 60 × 40 × 10 mm", text: $prompt, axis: .vertical)
                    .lineLimit(3...6).textFieldStyle(.roundedBorder).disabled(generating)
            } else {
                Text("El modelo local de Apple Intelligence no está disponible. Comprueba su activación y descarga en Ajustes del Sistema.").foregroundStyle(.secondary)
            }
            if let issue { Text(issue).foregroundStyle(.red) }
            HStack {
                if generating { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cerrar") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Preparar propuesta") { generating = true }.keyboardShortcut(.defaultAction)
                    .disabled(generating || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || prompt.count > 500)
            }
        }
        .padding(24).frame(width: 480)
        .task(id: generating) {
            guard generating else { return }
            defer { generating = false }
            issue = nil
            do {
                let proposal = try await PartProposal.request(prompt)
                try Task.checkCancellation()
                let feature = try proposal.feature(body: bodyID)
                dismiss()
                propose(feature)
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription }
            }
        }
    }
}
