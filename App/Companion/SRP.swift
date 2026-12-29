import CryptoKit
import Foundation

// MARK: - Minimal unsigned big integer (just enough for SRP-6a / 3072-bit)

struct BigUInt: Comparable {
    /// Little-endian 32-bit limbs, normalized (no high zero limbs).
    private(set) var limbs: [UInt32]

    init(limbs: [UInt32]) {
        self.limbs = limbs
        while self.limbs.last == 0 { self.limbs.removeLast() }
    }

    init(_ v: UInt32) { self.init(limbs: [v]) }

    /// Big-endian bytes.
    init<B: Collection>(bytes: B) where B.Element == UInt8 {
        let b = [UInt8](bytes)
        var l: [UInt32] = []
        var i = b.count
        while i > 0 {
            let start = max(0, i - 4)
            l.append(b[start..<i].reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
            i = start
        }
        self.init(limbs: l)
    }

    init(hex: String) {
        let clean = hex.filter { !$0.isWhitespace }
        var bytes: [UInt8] = []
        var idx = clean.startIndex
        if clean.count % 2 == 1 {
            bytes.append(UInt8(String(clean[idx]), radix: 16)!)
            idx = clean.index(after: idx)
        }
        while idx < clean.endIndex {
            let next = clean.index(idx, offsetBy: 2)
            bytes.append(UInt8(clean[idx..<next], radix: 16)!)
            idx = next
        }
        self.init(bytes: bytes)
    }

    /// Big-endian bytes, minimal length unless padded.
    func bytes(padTo length: Int = 0) -> Data {
        var out: [UInt8] = []
        for w in limbs.reversed() {
            out += [UInt8(w >> 24), UInt8(w >> 16 & 0xFF), UInt8(w >> 8 & 0xFF), UInt8(w & 0xFF)]
        }
        while out.first == 0 { out.removeFirst() }
        if out.count < length { out = [UInt8](repeating: 0, count: length - out.count) + out }
        return Data(out)
    }

    var bitWidth: Int {
        guard let top = limbs.last else { return 0 }
        return (limbs.count - 1) * 32 + (32 - top.leadingZeroBitCount)
    }

    func bit(_ i: Int) -> Bool {
        let w = i / 32
        return w < limbs.count && (limbs[w] >> UInt32(i % 32)) & 1 == 1
    }

    static func < (a: BigUInt, b: BigUInt) -> Bool {
        if a.limbs.count != b.limbs.count { return a.limbs.count < b.limbs.count }
        for i in stride(from: a.limbs.count - 1, through: 0, by: -1) where a.limbs[i] != b.limbs[i] {
            return a.limbs[i] < b.limbs[i]
        }
        return false
    }

    static func + (a: BigUInt, b: BigUInt) -> BigUInt {
        let n = max(a.limbs.count, b.limbs.count)
        var out = [UInt32](repeating: 0, count: n + 1)
        var carry: UInt64 = 0
        for i in 0..<n {
            let s = UInt64(i < a.limbs.count ? a.limbs[i] : 0) + UInt64(i < b.limbs.count ? b.limbs[i] : 0) + carry
            out[i] = UInt32(truncatingIfNeeded: s)
            carry = s >> 32
        }
        out[n] = UInt32(carry)
        return BigUInt(limbs: out)
    }

    /// Requires a >= b.
    static func - (a: BigUInt, b: BigUInt) -> BigUInt {
        var out = a.limbs
        var borrow: Int64 = 0
        for i in 0..<out.count {
            var d = Int64(out[i]) - Int64(i < b.limbs.count ? b.limbs[i] : 0) - borrow
            if d < 0 { d += 1 << 32; borrow = 1 } else { borrow = 0 }
            out[i] = UInt32(d)
        }
        return BigUInt(limbs: out)
    }

    static func * (a: BigUInt, b: BigUInt) -> BigUInt {
        if a.limbs.isEmpty || b.limbs.isEmpty { return BigUInt(limbs: []) }
        var out = [UInt32](repeating: 0, count: a.limbs.count + b.limbs.count)
        for i in 0..<a.limbs.count {
            var carry: UInt64 = 0
            let ai = UInt64(a.limbs[i])
            for j in 0..<b.limbs.count {
                let t = UInt64(out[i + j]) + ai * UInt64(b.limbs[j]) + carry
                out[i + j] = UInt32(truncatingIfNeeded: t)
                carry = t >> 32
            }
            out[i + b.limbs.count] = UInt32(carry)
        }
        return BigUInt(limbs: out)
    }
}

/// Montgomery arithmetic modulo an odd modulus.
struct Montgomery {
    let modulus: BigUInt
    private let n: [UInt32]
    private let s: Int
    private let nPrime: UInt32
    private var r2: [UInt32] = []

    init(modulus: BigUInt) {
        self.modulus = modulus
        n = modulus.limbs
        s = n.count
        var inv: UInt32 = 1
        for _ in 0..<5 { inv = inv &* (2 &- n[0] &* inv) }
        nPrime = 0 &- inv
        var x = BigUInt(1)
        for _ in 0..<(64 * s) {
            x = x + x
            if !(x < modulus) { x = x - modulus }
        }
        r2 = padded(x)
    }

    private func padded(_ x: BigUInt) -> [UInt32] {
        var l = x.limbs
        while l.count < s { l.append(0) }
        return l
    }

    /// CIOS Montgomery product: a * b * R^-1 mod n.
    private func mul(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
        var t = [UInt32](repeating: 0, count: s + 2)
        for i in 0..<s {
            var c: UInt64 = 0
            let bi = UInt64(b[i])
            for j in 0..<s {
                let v = UInt64(t[j]) + UInt64(a[j]) * bi + c
                t[j] = UInt32(truncatingIfNeeded: v)
                c = v >> 32
            }
            var v = UInt64(t[s]) + c
            t[s] = UInt32(truncatingIfNeeded: v)
            t[s + 1] = UInt32(v >> 32)
            let m = UInt64(t[0] &* nPrime)
            v = UInt64(t[0]) + m * UInt64(n[0])
            c = v >> 32
            for j in 1..<s {
                v = UInt64(t[j]) + m * UInt64(n[j]) + c
                t[j - 1] = UInt32(truncatingIfNeeded: v)
                c = v >> 32
            }
            v = UInt64(t[s]) + c
            t[s - 1] = UInt32(truncatingIfNeeded: v)
            t[s] = t[s + 1] &+ UInt32(v >> 32)
        }
        var r = BigUInt(limbs: Array(t[0...s]))
        if !(r < modulus) { r = r - modulus }
        return padded(r)
    }

    func modMul(_ a: BigUInt, _ b: BigUInt) -> BigUInt {
        BigUInt(limbs: mul(mul(padded(a), padded(b)), r2))
    }

    func pow(_ base: BigUInt, _ exp: BigUInt) -> BigUInt {
        let bm = mul(padded(base), r2)
        var r = mul(padded(BigUInt(1)), r2)
        for i in stride(from: exp.bitWidth - 1, through: 0, by: -1) {
            r = mul(r, r)
            if exp.bit(i) { r = mul(r, bm) }
        }
        return BigUInt(limbs: mul(r, padded(BigUInt(1))))
    }
}

// MARK: - SRP-6a client (RFC 5054 3072-bit group, SHA-512), as used by HAP pair-setup

struct SRPClient {
    static let N = BigUInt(hex: """
        FFFFFFFFFFFFFFFFC90FDAA22168C234C4C6628B80DC1CD129024E088A67CC74020BBEA63B139B22514A08798E3404DD
        EF9519B3CD3A431B302B0A6DF25F14374FE1356D6D51C245E485B576625E7EC6F44C42E9A637ED6B0BFF5CB6F406B7ED
        EE386BFB5A899FA5AE9F24117C4B1FE649286651ECE45B3DC2007CB8A163BF0598DA48361C55D39A69163FA8FD24CF5F
        83655D23DCA3AD961C62F356208552BB9ED529077096966D670C354E4ABC9804F1746C08CA18217C32905E462E36CE3B
        E39E772C180E86039B2783A2EC07A28FB5C55DF06F4C52C9DE2BCBF6955817183995497CEA956AE515D2261898FA0510
        15728E5A8AAAC42DAD33170D04507A33A85521ABDF1CBA64ECFB850458DBEF0A8AEA71575D060C7DB3970F85A6E1E4C7
        ABF5AE8CDB0933D71E8C94E04A25619DCEE3D2261AD2EE6BF12FFA06D98A0864D87602733EC86A64521F2B18177B200C
        BBE117577A615D6C770988C0BAD946E208E24FA074E5AB3143DB5BFCE0FD108E4B82D120A93AD2CAFFFFFFFFFFFFFFFF
        """)
    static let g = BigUInt(5)
    static let mont = Montgomery(modulus: N)
    static let username = "Pair-Setup"

    let a: BigUInt
    let A: BigUInt

    init() {
        var r = SystemRandomNumberGenerator()
        a = BigUInt(bytes: (0..<32).map { _ in UInt8.random(in: 0...255, using: &r) })
        A = Self.mont.pow(Self.g, a)
    }

    private static func H(_ parts: Data...) -> Data {
        var h = SHA512()
        parts.forEach { h.update(data: $0) }
        return Data(h.finalize())
    }

    struct Result {
        let publicKey: Data   // A
        let proof: Data       // M1
        let expectedServerProof: Data  // M2
        let sessionKey: Data  // K
    }

    struct SRPError: Error {}

    func process(pin: String, salt: Data, serverPublicKey: Data) throws -> Result {
        let N = Self.N, g = Self.g, mont = Self.mont
        let padLen = N.bytes().count
        let B = BigUInt(bytes: serverPublicKey)
        guard !B.limbs.isEmpty, B < N else { throw SRPError() }

        let k = BigUInt(bytes: Self.H(N.bytes(), g.bytes(padTo: padLen)))
        let saltMin = BigUInt(bytes: salt).bytes()
        let x = BigUInt(bytes: Self.H(saltMin, Self.H(Data("\(Self.username):\(pin)".utf8))))
        let u = BigUInt(bytes: Self.H(A.bytes(padTo: padLen), B.bytes(padTo: padLen)))
        guard !u.limbs.isEmpty else { throw SRPError() }

        let kv = mont.modMul(k, mont.pow(g, x))
        let base = kv < B || kv == B ? B - kv : (B + N) - kv
        let S = mont.pow(base, a + u * x)
        let K = Self.H(S.bytes())

        let hN = [UInt8](Self.H(N.bytes()))
        let hg = [UInt8](Self.H(g.bytes()))
        let xorNg = BigUInt(bytes: zip(hN, hg).map { $0 ^ $1 }).bytes()
        let M1 = Self.H(xorNg, Self.H(Data(Self.username.utf8)), saltMin, A.bytes(), B.bytes(), K)
        let M2 = Self.H(A.bytes(), M1, K)
        return Result(publicKey: A.bytes(), proof: M1, expectedServerProof: M2, sessionKey: K)
    }
}
