import Foundation

/// Reimplementation of java.util.Random. The shrinking-zone path is generated
/// from a shared game-id seed, so iOS and Android must produce the same values.
struct JavaRandom {
    private var seed: UInt64

    init(seed: Int64) {
        let mask: UInt64 = (1 << 48) - 1
        self.seed = (UInt64(bitPattern: seed) ^ 0x5DEECE66D) & mask
    }

    private mutating func next(_ bits: Int) -> UInt32 {
        let mask: UInt64 = (1 << 48) - 1
        seed = (seed &* 0x5DEECE66D &+ 0xB) & mask
        return UInt32(truncatingIfNeeded: seed >> UInt64(48 - bits))
    }

    mutating func nextDouble() -> Double {
        let high = UInt64(next(26)) << 27
        let low = UInt64(next(27))
        return Double(high + low) / Double(1 << 53)
    }

    mutating func nextInt(_ bound: Int) -> Int {
        precondition(bound > 0)
        if bound & (bound - 1) == 0 {
            let bits = UInt64(next(31))
            return Int((bits &* UInt64(bound)) >> 31)
        }
        var bits: UInt32
        var value: UInt32
        repeat {
            bits = next(31)
            value = bits % UInt32(bound)
        } while Int32(bitPattern: bits &- value &+ UInt32(bound - 1)) < 0
        return Int(value)
    }
}
