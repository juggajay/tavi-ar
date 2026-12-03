import AlignKit
import RealityKit
import simd

extension Vec3 {
    init(_ value: SIMD3<Float>) { self.init(Double(value.x), Double(value.y), Double(value.z)) }
    var floatVector: SIMD3<Float> { SIMD3(Float(x), Float(y), Float(z)) }
}

extension Alignment {
    var realityTransform: Transform {
        Transform(scale: SIMD3(repeating: 1), rotation: simd_quatf(angle: Float(yaw), axis: SIMD3(0, 1, 0)),
                  translation: translation.floatVector)
    }
}
