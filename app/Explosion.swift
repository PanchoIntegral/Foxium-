import SwiftUI
import simd

/// Displacement of each body at 100 % separation, independent of the order of `bodies`.
func explosionDirections(_ bodies: [Body]) -> [UUID: SIMD3<Float>] {
    guard let first = bodies.first else { return [:] }
    let low = bodies.reduce(first.minimum) { simd_min($0,$1.minimum) }
    let high = bodies.reduce(first.maximum) { simd_max($0,$1.maximum) }
    let middle = (low+high)/2, radius = length(high-low)/2
    let parts = bodies.map { (id: $0.id,center: ($0.minimum+$0.maximum)/2) }.sorted { $0.id.uuidString < $1.id.uuidString }
    var ranks: [UUID: Int] = [:]
    var result: [UUID: SIMD3<Float>] = [:]
    for part in parts {
        result[part.id] = part.center-middle
        // Concentric bodies share the outward direction, so each neighbour takes its own extra one.
        let near = parts.filter { $0.id != part.id && distance($0.center,part.center) < radius*0.1 }
        guard !near.isEmpty else { continue }
        let used = Set(near.compactMap { ranks[$0.id] })
        let rank = (0...near.count).first { !used.contains($0) }!
        ranks[part.id] = rank
        let angle = Float(rank-2)*2.3999632 // golden angle: never repeats a direction
        let extra: SIMD3<Float> = rank < 2 ? [0,0,rank == 0 ? 1 : -1] : [cos(angle),sin(angle),0]
        result[part.id]! += extra*radius
    }
    return result
}

struct ExplodedView: View {
    let bodies: [Body]
    let selected: Set<UUID>
    @Environment(\.closeSheet) private var dismiss
    @State private var separation = 1.0
    @State private var camera = "Isométrica"
    @State private var action = 1

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Label("Vista explosionada",systemImage: "square.stack.3d.up").font(.headline)
                Spacer()
                CameraMenu(camera: $camera,action: $action)
                Button("Cerrar") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            MotionViewport(bodies: bodies,playback: nil,camera: camera,action: action,selected: selected,
                           offsets: explosionDirections(bodies).mapValues { $0*Float(separation) })
                .clipShape(RoundedRectangle(cornerRadius: 8))
            HStack {
                Text("Separación").accessibilityHidden(true)
                Slider(value: $separation,in: 0...3)
                    .accessibilityLabel("Separación entre cuerpos")
                    .accessibilityValue(separation.formatted(.percent.precision(.fractionLength(0))))
                Text(separation.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit().frame(width: 55)
                    .accessibilityHidden(true)
                Button("Restablecer") { separation = 0 }.disabled(separation == 0)
                    .help("Devuelve los cuerpos a su posición original")
            }
            Text("Solo cambia la presentación. El documento conserva sus posiciones.").font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(minWidth: 710,idealWidth: 890,minHeight: 475,idealHeight: 600)
    }
}
