import XCTest
@testable import AlignKit

final class ManifestTests: XCTestCase {
    let base = URL(string: "https://host/session/key/manifest.json")!
    private func data(_ changes: [String: Any] = [:], removing: String? = nil) throws -> Data {
        var json: [String: Any] = ["version": 1, "title": "Frame", "model_url": "model.usdz", "units": "m",
            "points": [["id": "A", "label": "First", "at": [0, 0, 0]], ["id": "B", "label": "Next", "at": [6, 0, 0]]],
            "unknown_future_field": true]
        changes.forEach { json[$0.key] = $0.value }
        if let removing { json.removeValue(forKey: removing) }
        return try JSONSerialization.data(withJSONObject: json)
    }
    func testRelativeURLsAndOptionalFields() throws {
        let result = try Manifest.parse(data(["log_url": "../log"]), relativeTo: base)
        XCTAssertEqual(result.modelURL?.absoluteString, "https://host/session/key/model.usdz")
        XCTAssertEqual(result.logURL?.absoluteString, "https://host/session/log")
        XCTAssertEqual(result.points[1].at, Vec3(6, 0, 0))
        XCTAssertTrue(result.outline.isEmpty); XCTAssertTrue(result.pieces.isEmpty)
    }
    func testFullContractAndAbsoluteURL() throws {
        let result = try Manifest.parse(data(["model_url": "https://other/model.usdz", "outline": [[0, 0, 0], [6, 0, 0], [6, 0, -4]],
            "pieces": [["name": "Wall W1", "entities": ["1/stud-0", "1/plate-b"]]]]), relativeTo: base)
        XCTAssertEqual(result.modelURL?.host, "other")
        XCTAssertEqual(result.outline.count, 3)
        XCTAssertEqual(result.pieces[0].entities.count, 2)
    }
    func testRequiredValidation() throws {
        let invalidCases: [[String: Any]] = [["version": 2], ["units": "mm"], ["points": []], ["model_url": ""],
                                           ["model_url": "http://host/model.usdz"], ["log_url": "file:///log"]]
        for changes in invalidCases {
            XCTAssertThrowsError(try Manifest.parse(data(changes), relativeTo: base))
        }
        XCTAssertThrowsError(try Manifest.parse(data(removing: "model_url"), relativeTo: base)) {
            XCTAssertTrue($0.localizedDescription.contains("address is missing"))
        }
        XCTAssertThrowsError(try Manifest.parse(Data("not json".utf8), relativeTo: base))
        let duplicate = [["id": "A", "label": "First", "at": [0, 0, 0]], ["id": "A", "label": "Second", "at": [3, 0, 0]]]
        XCTAssertThrowsError(try Manifest.parse(data(["points": duplicate]), relativeTo: base))
        let badVector = [["id": "A", "label": "First", "at": [0, 0]], ["id": "B", "label": "Next", "at": [3, 0, 0]]]
        XCTAssertThrowsError(try Manifest.parse(data(["points": badVector]), relativeTo: base))
    }
    func testDeepLinkPercentEncodingAndEmbeddedQuery() throws {
        let url = "https://host/key/manifest.json?key=a%2Fb&part=1"
        var parts = URLComponents()
        parts.scheme = "taviar"; parts.host = "open"
        parts.queryItems = [URLQueryItem(name: "manifest", value: url)]
        XCTAssertEqual(try DeepLink.manifestURL(from: parts.url!).absoluteString, url)
    }
    func testBadLinksAndURLSchemes() throws {
        for text in ["taviar://open", "taviar://wrong?manifest=https%3A%2F%2Fhost%2Fm", "taviar://open?manifest=relative",
                     "taviar://open?manifest=https://host/a&manifest=https://host/b", "taviar://open?manifest=http://host/a"] {
            XCTAssertThrowsError(try DeepLink.manifestURL(from: URL(string: text)!))
        }
        for text in ["https://host/a", "http://localhost:8000/a", "http://127.0.0.1:8000/a"] {
            XCTAssertNoThrow(try SafeURL.validate(URL(string: text)!))
        }
        for text in ["http://localhost.example/a", "file:///a", "https://user:password@host/a", "http://192.168.1.2/a"] {
            XCTAssertThrowsError(try SafeURL.validate(URL(string: text)!))
        }
    }
    func testSanitisedNames() {
        XCTAssertEqual(sanitisedEntityName("1/stud-0"), "1_stud_0")
        XCTAssertEqual(sanitisedEntityName("A é.🔨"), "A____")
        XCTAssertTrue(entityNameMatches("1/stud-0", requested: "1/stud-0"))
        XCTAssertTrue(entityNameMatches("1_stud_0", requested: "1/stud-0"))
        XCTAssertFalse(entityNameMatches("1_stud_1", requested: "1/stud-0"))
    }
    func testConvexPlanOutline() {
        let corners = [Vec3(0, 0, 0), Vec3(6, 0, 0), Vec3(6, 0, -4), Vec3(0, 0, -4)]
        let hull = convexFloorOutline([corners[2], corners[0], Vec3(3, 0, -2), corners[3], corners[1], corners[0]])
        XCTAssertEqual(hull.count, 4)
        for corner in corners { XCTAssertTrue(hull.contains(corner)) }
        XCTAssertEqual(convexFloorOutline([]), [])
        XCTAssertEqual(convexFloorOutline([corners[0], corners[1]]), [corners[0], corners[1]])
    }
}
