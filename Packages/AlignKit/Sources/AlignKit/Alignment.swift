import Foundation

public struct Vec3: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double
    public init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }
    public static let zero = Vec3(0, 0, 0)
    public static func + (a: Self, b: Self) -> Self { Self(a.x + b.x, a.y + b.y, a.z + b.z) }
    public static func - (a: Self, b: Self) -> Self { Self(a.x - b.x, a.y - b.y, a.z - b.z) }
    public static func / (a: Self, b: Double) -> Self { Self(a.x / b, a.y / b, a.z / b) }
    public var length: Double { sqrt(x * x + y * y + z * z) }
    public var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite }
}

public struct PointPair: Sendable {
    public let id: String
    public let model: Vec3
    public let world: Vec3
    public init(id: String, model: Vec3, world: Vec3) { self.id = id; self.model = model; self.world = world }
}

public struct Alignment: Sendable {
    public var yaw: Double
    public var translation: Vec3
    public let residuals: [Double]
    public let rmsError: Double
    public func rotate(_ p: Vec3) -> Vec3 {
        Vec3(cos(yaw) * p.x + sin(yaw) * p.z, p.y, -sin(yaw) * p.x + cos(yaw) * p.z)
    }
    public func apply(_ p: Vec3) -> Vec3 { rotate(p) + translation }
}

public enum AlignmentError: Error, LocalizedError, Equatable {
    case pointCount
    case invalidNumber
    case tooClose(String, String, String)
    case distanceMismatch(String, String, Double)
    case noHeading
    public var errorDescription: String? {
        switch self {
        case .pointCount: return "Use between two and eight points."
        case .invalidNumber: return "A point has an invalid position."
        case let .tooClose(a, b, space): return "Points \(a) and \(b) are too close in the \(space). Use points at least 300 mm apart."
        case let .distanceMismatch(a, b, difference):
            return "Points \(a) and \(b) disagree by \(millimetres(difference)). Check the corners and try again."
        case .noHeading: return "These points do not give a clear direction along the floor. Choose different corners."
        }
    }
}

public enum AlignmentSolver {
    public static func solve(_ pairs: [PointPair], relativeTolerance: Double = 0.05, absoluteTolerance: Double = 0.15) throws -> Alignment {
        guard (2...8).contains(pairs.count) else { throw AlignmentError.pointCount }
        guard pairs.allSatisfy({ $0.model.isFinite && $0.world.isFinite }),
              relativeTolerance.isFinite, absoluteTolerance.isFinite,
              relativeTolerance >= 0, absoluteTolerance >= 0 else { throw AlignmentError.invalidNumber }
        for i in 0..<pairs.count {
            for j in (i + 1)..<pairs.count {
                let m = (pairs[i].model - pairs[j].model).length
                let w = (pairs[i].world - pairs[j].world).length
                if m < 0.3 { throw AlignmentError.tooClose(pairs[i].id, pairs[j].id, "model") }
                if w < 0.3 { throw AlignmentError.tooClose(pairs[i].id, pairs[j].id, "real world") }
                let difference = abs(w - m)
                if difference > max(absoluteTolerance, relativeTolerance * m) {
                    throw AlignmentError.distanceMismatch(pairs[i].id, pairs[j].id, difference)
                }
            }
        }
        let count = Double(pairs.count)
        let mc = pairs.reduce(Vec3.zero) { $0 + $1.model } / count
        let wc = pairs.reduce(Vec3.zero) { $0 + $1.world } / count
        var dot = 0.0
        var cross = 0.0
        for pair in pairs {
            let m = pair.model - mc
            let w = pair.world - wc
            dot += m.x * w.x + m.z * w.z
            cross += m.z * w.x - m.x * w.z
        }
        guard hypot(dot, cross) > 1e-10 else { throw AlignmentError.noHeading }
        var result = Alignment(yaw: atan2(cross, dot), translation: .zero, residuals: [], rmsError: 0)
        result.translation = wc - result.rotate(mc)
        let residuals = pairs.map { (result.apply($0.model) - $0.world).length }
        return Alignment(yaw: result.yaw, translation: result.translation, residuals: residuals,
                         rmsError: sqrt(residuals.reduce(0) { $0 + $1 * $1 } / count))
    }
}

public func millimetres(_ metres: Double) -> String {
    guard metres.isFinite else { return "— mm" }
    return String(format: "%.0f mm", locale: Locale(identifier: "en_US_POSIX"), metres * 1000)
}
