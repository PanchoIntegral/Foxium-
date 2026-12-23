import Foundation
import simd

// Local diagnosis: the Jacobian rank belongs to one position. Where segments align, the count
// may exceed the real mobility and a search from nearby positions may miss a distant solution.
struct SketchDiagnosis: Equatable {
    var freedom: Int?         // Nil if the rules are incompatible. An upper bound if `outside` is not empty.
    var dependent: [Int] = [] // Segment indices, as in the other lists.
    var conflicting: [Int] = []
    var outside: [Int] = []

    func lines(for sketch: PolygonSketch) -> [String] {
        func names(_ list: [Int]) -> String { list.map(sketch.segmentName).joined(separator: ", ") }
        var lines: [String] = []
        if let freedom {
            let unit = freedom == 1 ? "grado" : "grados"
            lines.append(outside.isEmpty ? "\(freedom) \(unit) de libertad."
                         : "Cálculo parcial. Como máximo \(freedom) \(unit) de libertad.")
        } else { lines.append("Reglas incompatibles en \(names(conflicting)). Libera una.") }
        if !dependent.isEmpty { lines.append("Reglas dependientes en \(names(dependent)). Alguna sobra.") }
        if !outside.isEmpty {
            lines.append("Fuera del cálculo: " + outside.map { i in
                let vertex = sketch.vertices[i]
                let reasons = (vertex.rule.isLinear ? [] : [vertex.rule.rawValue.lowercased()])
                    + (sketch.isArc(i) ? ["arco, solo cuenta su cuerda"] : [])
                return "\(sketch.segmentName(i)) (\(reasons.joined(separator: ", ")))"
            }.joined(separator: ", ") + ".")
        }
        return lines
    }
}

private extension SegmentRule {
    var isLinear: Bool { self == .free || self == .horizontal || self == .vertical }
}

extension PolygonSketch {
    func segmentName(_ i: Int) -> String { "P\(i+1) → P\(next(i)+1)" }
    fileprivate func isArc(_ i: Int) -> Bool { (vertices[i].arcDegrees ?? 0) != 0 }

    func diagnose() -> SketchDiagnosis {
        let count = vertices.count, n = 2*count
        let segments = 0..<(isPath || count < 3 ? max(0,count-1) : count)
        let outside = segments.filter { isArc($0) || !vertices[$0].rule.isLinear }
        guard count > 0 else { return SketchDiagnosis(freedom: 0) }

        // Centered and scaled to unit size, so the tolerances do not depend on the sketch.
        let positions = vertices.map(\.position)
        let center = positions.reduce(.zero,+) / Double(count)
        let size = (positions.map { length($0-center) } + segments.compactMap { vertices[$0].lockedLength }).max() ?? 0
        let scale = size > 0 ? size : 1
        let start = positions.flatMap { [($0.x-center.x)/scale, ($0.y-center.y)/scale] }

        typealias Row = (segment: Int?, residual: Double, terms: [(Int, Double)])
        func rows(_ q: [Double]) -> [Row] {
            var rows: [Row] = []
            for i in 0..<count where vertices[i].fixed == true {
                for k in [2*i,2*i+1] { rows.append((nil, q[k]-start[k], [(k,1)])) }
            }
            for i in segments {
                let a = 2*i, b = 2*next(i)
                let d = SIMD2(q[b]-q[a], q[b+1]-q[a+1])
                if vertices[i].rule == .horizontal { rows.append((i, d.y, [(a+1,-1),(b+1,1)])) }
                if vertices[i].rule == .vertical { rows.append((i, d.x, [(a,-1),(b,1)])) }
                if let locked = vertices[i].lockedLength {
                    let size = length(d)
                    let unit = size > 1e-12 ? d/size : [1,0]
                    rows.append((i, size-locked/scale, [(a,-unit.x),(a+1,-unit.y),(b,unit.x),(b+1,unit.y)]))
                }
            }
            return rows
        }
        func error(_ rows: [Row]) -> Double { rows.reduce(0) { $0 + $1.residual*$1.residual } }

        // Levenberg-Marquardt. The damping also handles the free directions.
        func settle(_ start: [Double]) -> (q: [Double], rows: [Row]) {
            var q = start, current = rows(q), damping = 1e-3
            for _ in 0..<100 where damping < 1e8 && current.contains(where: { abs($0.residual) > 1e-13 }) {
                var matrix = [Double](repeating: 0,count: n*n), step = [Double](repeating: 0,count: n)
                for row in current {
                    for (i,x) in row.terms {
                        step[i] -= x*row.residual
                        for (j,y) in row.terms { matrix[i*n+j] += x*y }
                    }
                }
                guard step.contains(where: { abs($0) > 1e-13 }) else { break }
                for i in 0..<n { matrix[i*n+i] += damping }
                for i in 0..<n {
                    for j in (i+1)..<max(n,i+1) where matrix[j*n+i] != 0 {
                        let factor = matrix[j*n+i]/matrix[i*n+i]
                        for k in i..<n { matrix[j*n+k] -= factor*matrix[i*n+k] }
                        step[j] -= factor*step[i]
                    }
                }
                for i in (0..<n).reversed() {
                    for k in (i+1)..<max(n,i+1) { step[i] -= matrix[i*n+k]*step[k] }
                    step[i] /= matrix[i*n+i]
                }
                let trial = zip(q,step).map(+), next = rows(trial)
                if error(next) < error(current) {
                    q = trial
                    current = next
                    damping = max(damping/10,1e-10)
                } else { damping *= 10 }
            }
            return (q,current)
        }

        // Aligned points can hide a solution, so retry from slightly displaced positions.
        var best = settle(start)
        func solved() -> Bool { best.rows.allSatisfy { abs($0.residual) < 1e-9 } }
        for attempt in 1...3 where !solved() {
            let other = settle(start.enumerated().map { $1 + 0.1*sin(Double($0+1)*12.9898*Double(attempt)) })
            if error(other.rows) < error(best.rows) { best = other }
        }
        guard solved() else {
            // At the least-squares minimum only the rules pulling against each other keep a residual.
            let limit = 1e-3 * (best.rows.map { abs($0.residual) }.max() ?? 0)
            let segments = Set(best.rows.filter { abs($0.residual) > limit }.compactMap(\.segment))
            return SketchDiagnosis(freedom: nil,conflicting: segments.sorted(),outside: outside)
        }

        // Gauss-Jordan on the transposed Jacobian: a column without pivot is a combination of earlier rules.
        let m = best.rows.count
        var matrix = [Double](repeating: 0,count: n*m)
        for (column,row) in best.rows.enumerated() { for (i,x) in row.terms { matrix[i*m+column] = x } }
        var pivots: [Int] = [], dependent: Set<Int> = []
        for column in 0..<m {
            let rank = pivots.count
            let pivot = (rank..<n).max { abs(matrix[$0*m+column]) < abs(matrix[$1*m+column]) }
            guard let pivot, abs(matrix[pivot*m+column]) > 1e-7 else {
                dependent.insert(column)
                for i in 0..<rank where abs(matrix[i*m+column]) > 1e-7 { dependent.insert(pivots[i]) }
                continue
            }
            let divisor = matrix[pivot*m+column]
            for k in column..<m {
                let value = matrix[pivot*m+k]/divisor
                matrix[pivot*m+k] = matrix[rank*m+k]
                matrix[rank*m+k] = value
            }
            for i in 0..<n where i != rank && matrix[i*m+column] != 0 {
                let factor = matrix[i*m+column]
                for k in column..<m { matrix[i*m+k] -= factor*matrix[rank*m+k] }
            }
            pivots.append(column)
        }
        return SketchDiagnosis(freedom: n-pivots.count,
                               dependent: Set(dependent.compactMap { best.rows[$0].segment }).sorted(),outside: outside)
    }
}
