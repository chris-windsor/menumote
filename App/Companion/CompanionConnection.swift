import CryptoKit
import Foundation
import Network

enum FrameType: UInt8 {
    case noOp = 1
    case psStart = 3
    case psNext = 4
    case pvStart = 5
    case pvNext = 6
    case uOPACK = 7
    case eOPACK = 8
    case pOPACK = 9
}

struct CompanionError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Thread-safe "resume once" guard for continuations.
final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false
    func fire() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if fired { return false }
        fired = true
        return true
    }
}

/// Framed (and, after pair-verify, ChaCha20-Poly1305 encrypted) TCP link to a Companion service.
actor CompanionConnection {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "companion.connection")
    private var outKey: SymmetricKey?
    private var inKey: SymmetricKey?
    private var outCounter: UInt64 = 0
    private var inCounter: UInt64 = 0

    init(endpoint: NWEndpoint) {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 15
        connection = NWConnection(to: endpoint, using: NWParameters(tls: nil, tcp: tcp))
    }

    func open(timeout: TimeInterval = 8) async throws {
        let conn = connection
        let q = queue
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let once = OnceFlag()
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.fire() { cont.resume() }
                case .failed(let error), .waiting(let error):
                    if once.fire() { cont.resume(throwing: error) }
                case .cancelled:
                    if once.fire() { cont.resume(throwing: CompanionError("Connection cancelled")) }
                default: break
                }
            }
            conn.start(queue: q)
            q.asyncAfter(deadline: .now() + timeout) {
                if once.fire() {
                    conn.cancel()
                    cont.resume(throwing: CompanionError("Timed out connecting to Apple TV"))
                }
            }
        }
    }

    func close() {
        connection.cancel()
    }

    func enableEncryption(output: SymmetricKey, input: SymmetricKey) {
        outKey = output
        inKey = input
        outCounter = 0
        inCounter = 0
    }

    private static func nonce(_ counter: UInt64) throws -> ChaChaPoly.Nonce {
        var bytes = [UInt8](repeating: 0, count: 12)
        for i in 0..<8 { bytes[i] = UInt8(truncatingIfNeeded: counter >> (8 * UInt64(i))) }
        return try ChaChaPoly.Nonce(data: bytes)
    }

    func send(_ type: FrameType, _ payload: Data) async throws {
        let encrypt = outKey != nil && !payload.isEmpty
        let length = payload.count + (encrypt ? 16 : 0)
        let header = Data([type.rawValue, UInt8(length >> 16 & 0xFF), UInt8(length >> 8 & 0xFF), UInt8(length & 0xFF)])
        var body = payload
        if encrypt, let key = outKey {
            let box = try ChaChaPoly.seal(payload, using: key, nonce: Self.nonce(outCounter), authenticating: header)
            outCounter += 1
            body = box.ciphertext + box.tag
        }
        let conn = connection
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            conn.send(content: header + body, completion: .contentProcessed { error in
                if let error { cont.resume(throwing: error) } else { cont.resume() }
            })
        }
    }

    private func receive(exactly count: Int) async throws -> Data {
        var buffer = Data()
        let conn = connection
        while buffer.count < count {
            let needed = count - buffer.count
            let chunk: Data = try await withCheckedThrowingContinuation { cont in
                conn.receive(minimumIncompleteLength: 1, maximumLength: needed) { data, _, isComplete, error in
                    if let error { cont.resume(throwing: error) }
                    else if let data, !data.isEmpty { cont.resume(returning: data) }
                    else if isComplete { cont.resume(throwing: CompanionError("Apple TV closed the connection")) }
                    else { cont.resume(returning: Data()) }
                }
            }
            buffer.append(chunk)
        }
        return buffer
    }

    func receive() async throws -> (FrameType?, Data) {
        let header = try await receive(exactly: 4)
        let length = Int(header[1]) << 16 | Int(header[2]) << 8 | Int(header[3])
        var payload = length > 0 ? try await receive(exactly: length) : Data()
        if let key = inKey, payload.count >= 16 {
            let box = try ChaChaPoly.SealedBox(
                nonce: Self.nonce(inCounter),
                ciphertext: payload.prefix(payload.count - 16),
                tag: payload.suffix(16))
            inCounter += 1
            payload = try ChaChaPoly.open(box, using: key, authenticating: header)
        }
        return (FrameType(rawValue: header[0]), payload)
    }
}
