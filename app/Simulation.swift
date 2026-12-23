import SwiftUI
import MetalKit

struct MotionViewport: NSViewRepresentable {
    let bodies: [Body]
    let playback: Playback?
    let camera: String
    let action: Int
    var selected = Set<UUID>()
    var offsets: [UUID: SIMD3<Float>] = [:]

    func makeNSView(context: Context) -> MetalViewport {
        let view = MetalViewport()
        view.load(bodies)
        view.changeView = { [weak view] preset in
            if preset != "Libre" { view?.orient(preset) }
        }
        return view
    }

    func updateNSView(_ view: MetalViewport, context: Context) {
        if view.cameraAction != action {
            view.cameraAction = action
            view.orient(camera)
        }
        view.playback = playback
        view.selected = selected
        view.offsets = offsets
        let playing = playback?.playing == true
        view.enableSetNeedsDisplay = !playing
        view.isPaused = !playing
        if !playing { view.redraw() }
    }

    static func dismantleNSView(_ view: MetalViewport, coordinator: ()) {
        view.isPaused = true
        view.playback = nil
    }
}

struct CameraMenu: View {
    @Binding var camera: String
    @Binding var action: Int

    var body: some View {
        Menu("Vista") {
            ForEach(["Ajustar","Isométrica","Superior","Frontal","Lateral"],id: \.self) { preset in
                Button(preset) { camera = preset; action += 1 }
            }
        }.fixedSize()
    }
}

struct Simulation: View {
    let bodies: [Body]
    @Environment(\.closeSheet) private var dismiss
    @State private var clock = Playback()
    @State private var camera: String

    init(bodies: [Body]) {
        self.bodies = bodies
        _camera = State(initialValue: bodies.contains { $0.motion?.wheel != nil } ? "Superior" : "Isométrica")
    }
    @State private var action = 1
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Label("Simulación cinemática",systemImage:"gearshape.2").font(.headline)
                Spacer()
                CameraMenu(camera: $camera,action: $action)
                Button("Cerrar") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack(spacing: 12) {
                MotionViewport(bodies: bodies,playback: clock,camera: camera,action: action)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                ScrollView {
                    VStack(alignment: .leading,spacing: 12) {
                        ForEach(Array(bodies.enumerated()),id: \.element.id) { index,body in
                            if let motion = body.motion {
                                Text("Cuerpo \(index+1)").font(.headline)
                                switch motion {
                                case .gear(let wheel):
                                    Text("\(wheel.gear.teeth) dientes")
                                    speed(wheel.ratio)
                                case .bearing(let bearing,_):
                                    Text("Órbita de las bolas")
                                    speed(bearing.orbitalRatio)
                                case .joint(let joint,_):
                                    Text(joint.kind.rawValue)
                                    Text("\(joint.lower.formatted()) … \(joint.upper.formatted()) \(joint.unit)")
                                }
                                Divider()
                            }
                        }
                        Text("Una vuelta de entrada equivale a un ciclo de articulación. Sin cálculo de fuerzas ni colisiones.").font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity,alignment: .leading)
                }.frame(width: 158)
            }
            HStack {
                Button(clock.playing ? "Pausa" : "Reproducir",systemImage: clock.playing ? "pause.fill" : "play.fill") {
                    clock.update(at: now,running: !clock.playing)
                }.buttonStyle(.borderedProminent)
                Button("Reiniciar") { clock = Playback(rpm:clock.rpm) }
                Button("Invertir") { clock.update(at: now,running:clock.playing,speed: -clock.rpm) }
                Slider(value: Binding(get: { abs(clock.rpm) },set: { speed in
                    clock.update(at: now,running:clock.playing,speed: clock.rpm < 0 ? -speed : speed)
                }),in: 1...120,step: 1).accessibilityLabel("RPM de entrada")
                Text("\(clock.rpm.formatted()) RPM").monospacedDigit().frame(width: 85)
            }
        }.padding(18).frame(minWidth: 710,idealWidth: 890,minHeight: 475,idealHeight: 600)
    }

    private func speed(_ ratio: Double) -> some View {
        Text("\((ratio*clock.rpm).formatted(.number.precision(.fractionLength(0...2)))) RPM")
            .monospacedDigit().foregroundStyle(.secondary)
    }
}
