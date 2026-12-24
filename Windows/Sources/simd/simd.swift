// The part of Apple's simd library the game uses, for computers that don't have it.
import Foundation

public func dot<V: SIMD>(_ a: V, _ b: V) -> V.Scalar where V.Scalar: BinaryFloatingPoint { (a * b).sum() }
public func length_squared<V: SIMD>(_ a: V) -> V.Scalar where V.Scalar: BinaryFloatingPoint { dot(a, a) }
public func length<V: SIMD>(_ a: V) -> V.Scalar where V.Scalar: BinaryFloatingPoint { dot(a, a).squareRoot() }
public func distance<V: SIMD>(_ a: V, _ b: V) -> V.Scalar where V.Scalar: BinaryFloatingPoint { length(a - b) }
public func distance_squared<V: SIMD>(_ a: V, _ b: V) -> V.Scalar where V.Scalar: BinaryFloatingPoint { dot(a - b, a - b) }
public func normalize<V: SIMD>(_ a: V) -> V where V.Scalar: BinaryFloatingPoint { a / length(a) }
public func mix<V: SIMD>(_ a: V, _ b: V, t: V) -> V where V.Scalar: BinaryFloatingPoint { a + (b - a) * t }
public func mix<V: SIMD>(_ a: V, _ b: V, t: V.Scalar) -> V where V.Scalar: BinaryFloatingPoint { a + (b - a) * t }
public func cross<T: BinaryFloatingPoint & SIMDScalar>(_ a: SIMD3<T>, _ b: SIMD3<T>) -> SIMD3<T> {
    let x = a.y * b.z - a.z * b.y, y = a.z * b.x - a.x * b.z, z = a.x * b.y - a.y * b.x; return SIMD3(x, y, z)
}
public func simd_length<V: SIMD>(_ a: V) -> V.Scalar where V.Scalar: BinaryFloatingPoint { length(a) }
public func simd_distance<V: SIMD>(_ a: V, _ b: V) -> V.Scalar where V.Scalar: BinaryFloatingPoint { distance(a, b) }
public func simd_mix<V: SIMD>(_ a: V, _ b: V, _ t: V) -> V where V.Scalar: BinaryFloatingPoint { a + (b - a) * t }
public func simd_mix(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
public func simd_mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
public func simd_clamp<V: SIMD>(_ a: V, _ low: V, _ high: V) -> V where V.Scalar: Comparable { a.clamped(lowerBound: low, upperBound: high) }
public func simd_clamp(_ a: Float, _ low: Float, _ high: Float) -> Float { Swift.min(Swift.max(a, low), high) }
public func simd_clamp(_ a: Double, _ low: Double, _ high: Double) -> Double { Swift.min(Swift.max(a, low), high) }
public func simd_max<V: SIMD>(_ a: V, _ b: V) -> V where V.Scalar: Comparable { pointwiseMax(a, b) }
public func simd_min<V: SIMD>(_ a: V, _ b: V) -> V where V.Scalar: Comparable { pointwiseMin(a, b) }
public func simd_max(_ a: Float, _ b: Float) -> Float { Swift.max(a, b) }
public func simd_abs<V: SIMD>(_ a: V) -> V where V.Scalar: BinaryFloatingPoint { a.replacing(with: -a, where: a .< V(repeating: 0)) }
public func abs<V: SIMD>(_ a: V) -> V where V.Scalar: BinaryFloatingPoint { simd_abs(a) }

public struct simd_float3x3: Equatable {
    public var columns: (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)
    public init(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) { columns = (a, b, c) }
    public init(_ q: simd_quatf) { self.init(q.act(SIMD3(1, 0, 0)), q.act(SIMD3(0, 1, 0)), q.act(SIMD3(0, 0, 1))) }
    public static func == (a: Self, b: Self) -> Bool { a.columns == b.columns }
    public static func * (m: Self, v: SIMD3<Float>) -> SIMD3<Float> { let x = m.columns.0 * v.x, y = m.columns.1 * v.y; return x + y + m.columns.2 * v.z }
}

public struct simd_float4x4: Equatable {
    public var columns: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
    public init(_ a: SIMD4<Float>, _ b: SIMD4<Float>, _ c: SIMD4<Float>, _ d: SIMD4<Float>) { columns = (a, b, c, d) }
    public init(columns c: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)) { columns = c }
    public init(diagonal d: SIMD4<Float>) { self.init(SIMD4(d.x, 0, 0, 0), SIMD4(0, d.y, 0, 0), SIMD4(0, 0, d.z, 0), SIMD4(0, 0, 0, d.w)) }
    public init(_ q: simd_quatf) { let m = simd_float3x3(q); self.init(SIMD4(m.columns.0, 0), SIMD4(m.columns.1, 0), SIMD4(m.columns.2, 0), SIMD4(0, 0, 0, 1)) }
    public subscript(column: Int) -> SIMD4<Float> {
        get { [columns.0, columns.1, columns.2, columns.3][column] }
        set { switch column { case 0: columns.0 = newValue; case 1: columns.1 = newValue; case 2: columns.2 = newValue; default: columns.3 = newValue } }
    }
    public subscript(column: Int, row: Int) -> Float { get { self[column][row] } set { self[column][row] = newValue } }
    public static func == (a: Self, b: Self) -> Bool { a.columns == b.columns }
    public static func * (m: Self, v: SIMD4<Float>) -> SIMD4<Float> { let a = m.columns.0 * v.x + m.columns.1 * v.y, b = m.columns.2 * v.z + m.columns.3 * v.w; return a + b }
    public static func * (a: Self, b: Self) -> Self { Self(a * b.columns.0, a * b.columns.1, a * b.columns.2, a * b.columns.3) }
    public var transpose: Self {
        let c = columns
        return Self(SIMD4(c.0.x, c.1.x, c.2.x, c.3.x), SIMD4(c.0.y, c.1.y, c.2.y, c.3.y), SIMD4(c.0.z, c.1.z, c.2.z, c.3.z), SIMD4(c.0.w, c.1.w, c.2.w, c.3.w))
    }
    /// Gauss-Jordan elimination with row pivoting.
    public var inverse: Self {
        let t = transpose.columns, e = Self(diagonal: SIMD4(repeating: 1)).columns
        var a = [t.0, t.1, t.2, t.3], b = [e.0, e.1, e.2, e.3]
        for i in 0..<4 {
            let p = (i..<4).max { Swift.abs(a[$0][i]) < Swift.abs(a[$1][i]) }!
            a.swapAt(i, p); b.swapAt(i, p)
            let d = a[i][i]; a[i] /= d; b[i] /= d
            for r in 0..<4 where r != i { let f = a[r][i]; a[r] -= a[i] * f; b[r] -= b[i] * f }
        }
        return Self(b[0], b[1], b[2], b[3]).transpose
    }
}
public let matrix_identity_float4x4 = simd_float4x4(diagonal: SIMD4(repeating: 1))

public struct simd_quatf: Equatable {
    public var vector: SIMD4<Float>
    public var real: Float { vector.w }
    public var imag: SIMD3<Float> { SIMD3(vector.x, vector.y, vector.z) }
    public init(vector: SIMD4<Float>) { self.vector = vector }
    public init(ix: Float, iy: Float, iz: Float, r: Float) { vector = SIMD4(ix, iy, iz, r) }
    public init(real: Float, imag: SIMD3<Float>) { vector = SIMD4(imag, real) }
    public init(angle: Float, axis: SIMD3<Float>) { vector = SIMD4(axis * Foundation.sin(angle / 2), Foundation.cos(angle / 2)) }
    /// The shortest turn from one unit vector to another.
    public init(from a: SIMD3<Float>, to b: SIMD3<Float>) {
        let d = dot(a, b)
        if d < -0.999999 {
            let side = Swift.abs(a.x) < 0.8 ? SIMD3<Float>(1, 0, 0) : SIMD3<Float>(0, 1, 0)
            self.init(angle: .pi, axis: simdNormal(cross(a, side)))
        } else { self.init(vector: simdUnit(SIMD4(cross(a, b), 1 + d))) }
    }
    public init(_ m: simd_float3x3) {
        let (a, b, c) = m.columns, t = a.x + b.y + c.z
        var q: SIMD4<Float>
        if t > 0 { q = SIMD4(b.z - c.y, c.x - a.z, a.y - b.x, 1 + t) }
        else if a.x > b.y, a.x > c.z { q = SIMD4(1 + a.x - b.y - c.z, a.y + b.x, c.x + a.z, b.z - c.y) }
        else if b.y > c.z { q = SIMD4(a.y + b.x, 1 + b.y - a.x - c.z, b.z + c.y, c.x - a.z) }
        else { q = SIMD4(c.x + a.z, b.z + c.y, 1 + c.z - a.x - b.y, a.y - b.x) }
        q = simdUnit(q); vector = q
    }
    public var length: Float { dot(vector, vector).squareRoot() }
    public var angle: Float { 2 * Foundation.atan2(dot(imag, imag).squareRoot(), real) }
    public var normalized: Self { Self(vector: simdUnit(vector)) }
    public var conjugate: Self { Self(ix: -vector.x, iy: -vector.y, iz: -vector.z, r: vector.w) }
    public var inverse: Self { Self(vector: conjugate.vector / dot(vector, vector)) }
    public func act(_ v: SIMD3<Float>) -> SIMD3<Float> { let t = cross(imag, v) * 2; return v + t * real + cross(imag, t) }
    public static func * (a: Self, b: Self) -> Self {
        let i = b.imag * a.real + a.imag * b.real + cross(a.imag, b.imag); return Self(real: a.real * b.real - dot(a.imag, b.imag), imag: i)
    }
}
// Inside the quaternion, `length` means its own property, so these have other names.
private func simdUnit(_ v: SIMD4<Float>) -> SIMD4<Float> { v / dot(v, v).squareRoot() }
private func simdNormal(_ v: SIMD3<Float>) -> SIMD3<Float> { v / dot(v, v).squareRoot() }

public func simd_slerp(_ a: simd_quatf, _ b: simd_quatf, _ t: Float) -> simd_quatf {
    var d = dot(a.vector, b.vector), to = b.vector
    if d < 0 { d = -d; to = -to }
    if d > 0.9995 { return simd_quatf(vector: simdUnit(a.vector + (to - a.vector) * t)) }
    let angle = Foundation.acos(d), s = Foundation.sin(angle)
    return simd_quatf(vector: a.vector * (Foundation.sin((1 - t) * angle) / s) + to * (Foundation.sin(t * angle) / s))
}
