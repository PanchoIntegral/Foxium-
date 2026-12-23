import Foundation

struct BarLoad: Identifiable {
    let id = UUID()
    var position: Double? // mm from the start, on a node
    var force: Double? // N, positive toward the end of the bar
}

// Uniform straight bar split into equal axial elements, with one displacement per node.
struct BarAnalysis {
    static let scope = "Alcance: análisis 1D axial. No es un cálculo 3D de la pieza."
    static let hypotheses = "Hipótesis: barra recta de sección y material uniformes, elástica lineal, con pequeñas deformaciones y cargas centradas en el eje. "
        + "No evalúa flexión, pandeo, concentraciones de tensión, uniones ni fallo."

    struct Node: Identifiable {
        let id: Int
        let position, displacement: Double // mm
        let reaction: Double? // N, only at supports
    }
    struct Element: Identifiable {
        let id: Int
        let stress: Double // MPa, positive in tension
    }
    struct Solution {
        let nodes: [Node]
        let elements: [Element]
    }

    var length: Double? // mm
    var area: Double? // mm²
    var youngGPa: Double?
    var elements = 10
    var fixedStart = true, fixedEnd = false
    var loads: [BarLoad] = []

    // The only GPa to MPa (N/mm²) conversion.
    static func megapascals(_ gigapascals: Double) -> Double { gigapascals*1000 }

    private static let unsupported = CADFailure.message("Sistema singular: la barra no tiene apoyo y puede desplazarse libremente. Fija al menos un extremo.")
    private static let outOfRange = CADFailure.message("Los valores quedan fuera del rango de cálculo.")

    private func checked() throws -> (length: Double, area: Double, young: Double, forces: [Double]) {
        guard let length, length.isFinite, length > 0 else { throw CADFailure.message("La longitud debe ser un número positivo en mm.") }
        guard let area, area.isFinite, area > 0 else { throw CADFailure.message("El área debe ser un número positivo en mm².") }
        guard let youngGPa else {
            throw CADFailure.message("Falta el módulo de Young. Asigna a la pieza un material con módulo en GPa desde el inspector.")
        }
        guard youngGPa.isFinite, youngGPa > 0 else { throw CADFailure.message("El módulo de Young debe ser un número positivo en GPa.") }
        guard (1...1000).contains(elements) else { throw CADFailure.message("Usa entre 1 y 1000 elementos.") }
        var forces = [Double](repeating:0,count:elements+1)
        for load in loads {
            guard let force = load.force, force.isFinite else { throw CADFailure.message("Cada carga debe ser un número finito en N.") }
            guard let position = load.position, position >= 0, position <= length else {
                throw CADFailure.message("Cada carga debe estar entre 0 y la longitud de la barra, en mm.")
            }
            let place = position/length*Double(elements)
            // Room for typed decimals such as 33.333 for a third of 100 mm.
            guard abs(place-place.rounded()) <= 1e-3 else {
                throw CADFailure.message("La carga en \(position.formatted()) mm no coincide con un nodo. Hay uno cada \((length/Double(elements)).formatted()) mm; cambia la posición o el número de elementos.")
            }
            forces[Int(place.rounded())] += force
        }
        return (length,area,Self.megapascals(youngGPa),forces)
    }

    private func solution(_ length: Double, _ displacements: [Double], _ stresses: [Double], _ reaction: (Int) -> Double) throws -> Solution {
        let nodes = displacements.indices.map { i in
            Node(id:i,position:length*Double(i)/Double(elements),displacement:displacements[i],
                 reaction:(i == 0 && fixedStart) || (i == elements && fixedEnd) ? reaction(i) : nil)
        }
        guard (displacements + stresses + nodes.compactMap(\.reaction)).allSatisfy(\.isFinite) else { throw Self.outOfRange }
        return Solution(nodes:nodes,elements:stresses.enumerated().map { Element(id:$0.offset,stress:$0.element) })
    }

    /// Finite elements: assembles the tridiagonal stiffness matrix and solves the free nodes.
    func solve() throws -> Solution {
        let (length,area,young,forces) = try checked()
        let size = length/Double(elements), stiffness = young*area/size
        guard stiffness.isFinite, stiffness > 0 else { throw Self.outOfRange }
        var diagonal = [Double](repeating:0,count:elements+1), coupling = [Double](repeating:0,count:elements)
        for i in 0..<elements {
            diagonal[i] += stiffness
            diagonal[i+1] += stiffness
            coupling[i] -= stiffness
        }
        let free = (fixedStart ? 1 : 0)..<(fixedEnd ? elements : elements+1)
        var pivots = diagonal, u = [Double](repeating:0,count:elements+1)
        for i in free {
            u[i] = forces[i]
            if i > free.lowerBound {
                let ratio = coupling[i-1]/pivots[i-1]
                pivots[i] -= ratio*coupling[i-1]
                u[i] -= ratio*u[i-1]
            }
            // Relative to its own diagonal, so units do not matter. A supported bar never goes below 1/elements.
            guard pivots[i] > 1e-9*diagonal[i] else { throw Self.unsupported }
        }
        for i in free.reversed() {
            if i+1 < free.upperBound { u[i] -= coupling[i]*u[i+1] }
            u[i] /= pivots[i]
        }
        return try solution(length,u,(0..<elements).map { young*(u[$0+1]-u[$0])/size }) { i in
            diagonal[i]*u[i] + (i > 0 ? coupling[i-1]*u[i-1] : 0) + (i < elements ? coupling[i]*u[i+1] : 0) - forces[i]
        }
    }

    /// Closed-form solution from equilibrium and FL/(EA), without the stiffness matrix.
    func reference() throws -> Solution {
        let (length,area,young,forces) = try checked()
        guard fixedStart || fixedEnd else { throw Self.unsupported }
        let x = forces.indices.map { length*Double($0)/Double(elements) }
        let total = forces.reduce(0,+)
        let start = !fixedStart ? 0 : !fixedEnd ? -total : -zip(forces,x).reduce(0) { $0 + $1.0*(1-$1.1/length) }
        // Axial force to the right of each node, and stretch accumulated from the start.
        var axial = -start
        let normal = forces.map { axial -= $0; return axial }
        let stretch = x.map { p in (-start*p - zip(forces,x).reduce(0) { $0 + $1.0*max(p-$1.1,0) })/(young*area) }
        let origin = fixedStart ? 0 : -stretch[elements]
        return try solution(length,stretch.map { origin+$0 },normal.dropLast().map { $0/area }) { $0 == 0 ? start : -start-total }
    }
}

extension BarAnalysis {
    // Only an unmodified box or cylinder has a known section along Z. The user enters the rest.
    init(feature: Feature, material: PhysicalMaterial?) {
        switch feature.operation {
        case .box(let x,let y,let z): area = x*y; length = z
        case .cylinder(let r,let h): area = .pi*r*r; length = h
        default: break
        }
        youngGPa = material?.youngModulus
        loads = [BarLoad(position:length,force:1000)]
    }
}
