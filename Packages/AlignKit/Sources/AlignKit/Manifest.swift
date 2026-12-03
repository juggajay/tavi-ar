import Foundation

public enum InputError: Error, LocalizedError, Equatable {
    case message(String)
    public var errorDescription: String? { if case let .message(text) = self { return text }; return nil }
}

public enum SafeURL {
    public static func validate(_ url: URL) throws -> URL {
        guard let scheme = url.scheme?.lowercased(), let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil,
              scheme == "https" || (scheme == "http" && ["localhost", "127.0.0.1"].contains(host.lowercased())) else {
            throw InputError.message("Use an HTTPS address. Only localhost and 127.0.0.1 may use HTTP for testing.")
        }
        return url
    }
    public static func resolve(_ text: String, relativeTo base: URL) throws -> URL {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let url = URL(string: text, relativeTo: base)?.absoluteURL else {
            throw InputError.message("An address in the model details is missing or invalid.")
        }
        return try validate(url)
    }
}

public enum DeepLink {
    public static func manifestURL(from link: URL) throws -> URL {
        guard link.scheme?.lowercased() == "taviar", link.host?.lowercased() == "open",
              link.path.isEmpty || link.path == "/",
              let parts = URLComponents(url: link, resolvingAgainstBaseURL: false),
              let items = parts.queryItems?.filter({ $0.name == "manifest" }), items.count == 1,
              let text = items[0].value, let url = URL(string: text) else {
            throw InputError.message("This link is incomplete. Open the model from Tavi again.")
        }
        return try SafeURL.validate(url)
    }
}

public struct NamedPoint: Decodable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let at: Vec3
    enum CodingKeys: String, CodingKey { case id, label, at }
    public init(id: String, label: String, at: Vec3) { self.id = id; self.label = label; self.at = at }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = try c.decode(String.self, forKey: .label)
        at = try decodeVector(c.decode([Double].self, forKey: .at))
    }
}

private func decodeVector(_ values: [Double]) throws -> Vec3 {
    guard values.count == 3, values.allSatisfy({ $0.isFinite }) else {
        throw InputError.message("Each point needs three valid numbers in metres.")
    }
    return Vec3(values[0], values[1], values[2])
}

public struct Piece: Decodable, Equatable, Sendable {
    public let name: String
    public let entities: [String]
    public init(name: String, entities: [String]) { self.name = name; self.entities = entities }
}

public struct Manifest: Sendable {
    public let title: String
    public let modelURL: URL?
    public let logURL: URL?
    public let points: [NamedPoint]
    public let outline: [Vec3]
    public let pieces: [Piece]
    private struct Wire: Decodable {
        let version: Int
        let title: String
        let model_url: String?
        let log_url: String?
        let units: String
        let points: [NamedPoint]
        let outline: [[Double]]?
        let pieces: [Piece]?
    }
    public static func parse(_ data: Data, relativeTo url: URL) throws -> Manifest {
        let wire: Wire
        do { wire = try JSONDecoder().decode(Wire.self, from: data) }
        catch let error as InputError { throw error }
        catch { throw InputError.message("The model details are incomplete or are not valid JSON.") }
        guard wire.version == 1 else { throw InputError.message("This model needs a different version of Tavi AR.") }
        guard wire.units == "m" else { throw InputError.message("The model must use metres.") }
        guard wire.points.count >= 2 else { throw InputError.message("The model needs at least two named points.") }
        guard Set(wire.points.map(\.id)).count == wire.points.count,
              wire.points.allSatisfy({ !$0.id.isEmpty }) else { throw InputError.message("Each point needs its own name.") }
        guard let model = wire.model_url else { throw InputError.message("The model address is missing.") }
        return try Manifest(title: wire.title, modelURL: SafeURL.resolve(model, relativeTo: url),
                            logURL: wire.log_url.map { try SafeURL.resolve($0, relativeTo: url) },
                            points: wire.points, outline: (wire.outline ?? []).map(decodeVector), pieces: wire.pieces ?? [])
    }
    public static let sample = Manifest(title: "Sample 3 m × 2 m frame", modelURL: nil, logURL: nil,
        points: [NamedPoint(id: "A", label: "First corner", at: Vec3(0, 0, 0)),
                 NamedPoint(id: "B", label: "Along the 3 m edge", at: Vec3(3, 0, 0)),
                 NamedPoint(id: "C", label: "Opposite corner", at: Vec3(3, 0, -2)),
                 NamedPoint(id: "D", label: "Along the 2 m edge", at: Vec3(0, 0, -2))],
        outline: [Vec3(0, 0, 0), Vec3(3, 0, 0), Vec3(3, 0, -2), Vec3(0, 0, -2)],
        pieces: [Piece(name: "Posts", entities: ["Posts"]), Piece(name: "Top rails", entities: ["Top rails"])])
}

public func sanitisedEntityName(_ name: String) -> String {
    String(name.unicodeScalars.map { scalar -> Character in
        let v = scalar.value
        return ((65...90).contains(v) || (97...122).contains(v) || (48...57).contains(v) || v == 95) ? Character(String(scalar)) : "_"
    })
}

public func entityNameMatches(_ actual: String, requested: String) -> Bool {
    actual == requested || actual == sanitisedEntityName(requested)
}

/// A convex floor outline, without a repeated closing point. Y does not affect the order.
public func convexFloorOutline(_ points: [Vec3]) -> [Vec3] {
    let sorted = points.sorted { $0.x == $1.x ? $0.z < $1.z : $0.x < $1.x }
    var unique: [Vec3] = []
    for p in sorted where unique.last?.x != p.x || unique.last?.z != p.z { unique.append(p) }
    guard unique.count > 2 else { return unique }
    func cross(_ o: Vec3, _ a: Vec3, _ b: Vec3) -> Double {
        (a.x - o.x) * (b.z - o.z) - (a.z - o.z) * (b.x - o.x)
    }
    var lower: [Vec3] = []
    for p in unique {
        while lower.count >= 2 && cross(lower[lower.count - 2], lower[lower.count - 1], p) <= 0 { lower.removeLast() }
        lower.append(p)
    }
    var upper: [Vec3] = []
    for p in unique.reversed() {
        while upper.count >= 2 && cross(upper[upper.count - 2], upper[upper.count - 1], p) <= 0 { upper.removeLast() }
        upper.append(p)
    }
    return Array(lower.dropLast()) + Array(upper.dropLast())
}
