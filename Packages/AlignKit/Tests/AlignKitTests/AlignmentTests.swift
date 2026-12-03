import XCTest
@testable import AlignKit

final class AlignmentTests: XCTestCase {
    private let model = [Vec3(0, 0, 0), Vec3(6, 0, 0), Vec3(6, 0, -4)]
    private func transform(_ p: Vec3, yaw: Double, offset: Vec3) -> Vec3 {
        Vec3(cos(yaw) * p.x + sin(yaw) * p.z + offset.x, p.y + offset.y,
             -sin(yaw) * p.x + cos(yaw) * p.z + offset.z)
    }
    private func pairs(count: Int = 3, yaw: Double = 0.7, offset: Vec3 = Vec3(2, 0.4, -3)) -> [PointPair] {
        (0..<count).map { PointPair(id: String($0), model: model[$0], world: transform(model[$0], yaw: yaw, offset: offset)) }
    }
    private func assertVector(_ a: Vec3, _ b: Vec3, accuracy: Double = 1e-9, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.x, b.x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.z, b.z, accuracy: accuracy, file: file, line: line)
    }
    func testExactTwoAndThreePointRecovery() throws {
        for count in [2, 3] {
            let solved = try AlignmentSolver.solve(pairs(count: count))
            XCTAssertEqual(solved.yaw, 0.7, accuracy: 1e-10)
            assertVector(solved.translation, Vec3(2, 0.4, -3))
            XCTAssertEqual(solved.residuals.count, count)
            XCTAssertEqual(solved.rmsError, 0, accuracy: 1e-10)
        }
    }
    func testHalfTurn() throws {
        let input = pairs(yaw: .pi)
        let solved = try AlignmentSolver.solve(input)
        XCTAssertEqual(abs(solved.yaw), .pi, accuracy: 1e-10)
        for p in input { assertVector(solved.apply(p.model), p.world) }
    }
    func testEveryOrderProducesSameTransform() throws {
        let p = pairs()
        for order in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]] {
            let solved = try AlignmentSolver.solve(order.map { p[$0] })
            XCTAssertEqual(solved.yaw, 0.7, accuracy: 1e-10)
            assertVector(solved.translation, Vec3(2, 0.4, -3))
        }
    }
    func testNoiseAndResidualReporting() throws {
        let clean = pairs()
        let noises = [Vec3(0.015, 0.008, -0.01), Vec3(-0.01, -0.004, 0.02), Vec3(0.005, 0.002, -0.015)]
        let input = clean.enumerated().map { i, p in PointPair(id: p.id, model: p.model, world: p.world + noises[i]) }
        let solved = try AlignmentSolver.solve(input)
        XCTAssertEqual(solved.yaw, 0.7, accuracy: 0.01)
        assertVector(solved.translation, Vec3(2, 0.402, -3), accuracy: 0.03)
        XCTAssertGreaterThan(solved.rmsError, 0.001)
        XCTAssertLessThan(solved.rmsError, 0.03)
        for (i, p) in input.enumerated() {
            XCTAssertEqual(solved.residuals[i], (solved.apply(p.model) - p.world).length, accuracy: 1e-12)
        }
        XCTAssertEqual(solved.rmsError, sqrt(solved.residuals.reduce(0) { $0 + $1 * $1 } / 3), accuracy: 1e-12)
    }
    func testHeightIsMeanDifference() throws {
        let p = [PointPair(id: "A", model: Vec3(0, 1, 0), world: Vec3(0, 1.1, 0)),
                 PointPair(id: "B", model: Vec3(3, 1, 0), world: Vec3(3, 1.3, 0))]
        let solved = try AlignmentSolver.solve(p)
        XCTAssertEqual(solved.translation.y, 0.2, accuracy: 1e-10)
        XCTAssertEqual(solved.rmsError, 0.1, accuracy: 1e-10)
    }
    func testRejectsCloseModelAndWorldPoints() {
        let closeModel = [PointPair(id: "A", model: .zero, world: .zero),
                          PointPair(id: "B", model: Vec3(0.29, 0, 0), world: Vec3(1, 0, 0))]
        XCTAssertThrowsError(try AlignmentSolver.solve(closeModel)) {
            XCTAssertEqual($0 as? AlignmentError, .tooClose("A", "B", "model"))
        }
        let closeWorld = [PointPair(id: "A", model: .zero, world: .zero),
                          PointPair(id: "B", model: Vec3(1, 0, 0), world: Vec3(0.29, 0, 0))]
        XCTAssertThrowsError(try AlignmentSolver.solve(closeWorld)) {
            XCTAssertEqual($0 as? AlignmentError, .tooClose("A", "B", "real world"))
        }
    }
    func testMismatchNamesPairAndAmount() {
        let p = [PointPair(id: "A", model: .zero, world: .zero),
                 PointPair(id: "C", model: Vec3(6, 0, 0), world: Vec3(6.4, 0, 0))]
        XCTAssertThrowsError(try AlignmentSolver.solve(p)) { error in
            guard case let AlignmentError.distanceMismatch(a, b, amount) = error else { return XCTFail("Wrong error: \(error)") }
            XCTAssertEqual(a, "A"); XCTAssertEqual(b, "C")
            XCTAssertEqual(amount, 0.4, accuracy: 1e-10)
            XCTAssertTrue(error.localizedDescription.contains("400 mm"))
        }
    }
    func testToleranceUsesLargerOfAbsoluteAndRelative() throws {
        func input(_ modelDistance: Double, _ worldDistance: Double) -> [PointPair] {
            [PointPair(id: "A", model: .zero, world: .zero),
             PointPair(id: "B", model: Vec3(modelDistance, 0, 0), world: Vec3(worldDistance, 0, 0))]
        }
        _ = try AlignmentSolver.solve(input(1, 1.14))
        _ = try AlignmentSolver.solve(input(6, 6.29))
        XCTAssertThrowsError(try AlignmentSolver.solve(input(1, 1.16)))
        XCTAssertThrowsError(try AlignmentSolver.solve(input(6, 6.31)))
        XCTAssertThrowsError(try AlignmentSolver.solve(input(1, 1.1), relativeTolerance: 0, absoluteTolerance: 0.05))
    }
    func testChecksEveryPairIncludingThird() {
        let p = [PointPair(id: "A", model: .zero, world: .zero),
                 PointPair(id: "B", model: Vec3(6, 0, 0), world: Vec3(6, 0, 0)),
                 PointPair(id: "C", model: Vec3(6, 0, -4), world: Vec3(6, 0, 4))]
        // A mirrored triangle has the same lengths: it is accepted but must have a large residual.
        XCTAssertGreaterThan((try? AlignmentSolver.solve(p).rmsError) ?? 0, 1)
        let wrong = [p[0], p[1], PointPair(id: "C", model: p[2].model, world: Vec3(4, 0, -6))]
        XCTAssertThrowsError(try AlignmentSolver.solve(wrong)) { error in
            guard case let AlignmentError.distanceMismatch(a, b, _) = error else { return XCTFail("Wrong error") }
            XCTAssertEqual(a, "B"); XCTAssertEqual(b, "C")
        }
    }
    func testAcceptedLengthNoiseDoesNotChangeScale() throws {
        let p = [PointPair(id: "A", model: .zero, world: .zero),
                 PointPair(id: "B", model: Vec3(3, 0, 0), world: Vec3(3.1, 0, 0))]
        let solved = try AlignmentSolver.solve(p)
        XCTAssertEqual((solved.apply(p[1].model) - solved.apply(p[0].model)).length, 3, accuracy: 1e-10)
        XCTAssertEqual(solved.residuals[0], 0.05, accuracy: 1e-10)
        XCTAssertEqual(solved.residuals[1], 0.05, accuracy: 1e-10)
    }
    func testCountsFiniteValuesAndVerticalDegeneracy() throws {
        XCTAssertThrowsError(try AlignmentSolver.solve([]))
        XCTAssertThrowsError(try AlignmentSolver.solve(Array(pairs().prefix(1))))
        XCTAssertThrowsError(try AlignmentSolver.solve(Array(repeating: pairs()[0], count: 9)))
        let invalid = [PointPair(id: "A", model: .zero, world: Vec3(.nan, 0, 0)), pairs()[1]]
        XCTAssertThrowsError(try AlignmentSolver.solve(invalid)) { XCTAssertEqual($0 as? AlignmentError, .invalidNumber) }
        let vertical = [PointPair(id: "A", model: .zero, world: .zero),
                        PointPair(id: "B", model: Vec3(0, 1, 0), world: Vec3(0, 1, 0))]
        XCTAssertThrowsError(try AlignmentSolver.solve(vertical)) { XCTAssertEqual($0 as? AlignmentError, .noHeading) }
        let eight = (0..<8).map { i in PointPair(id: String(i), model: Vec3(Double(i), 0, 0), world: Vec3(Double(i), 0, 0)) }
        XCTAssertEqual(try AlignmentSolver.solve(eight).rmsError, 0, accuracy: 1e-10)
    }
    func testMillimetres() {
        XCTAssertEqual(millimetres(0.018), "18 mm")
        XCTAssertEqual(millimetres(1.2346), "1235 mm")
        XCTAssertEqual(millimetres(.nan), "— mm")
    }
}
