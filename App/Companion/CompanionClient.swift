import CryptoKit
import Foundation
import Network

/// Long-term pairing keys for one Apple TV.
struct PairingCredentials: Codable {
    var atvPublicKey: Data   // Apple TV's Ed25519 long-term public key
    var clientSecretKey: Data  // our Ed25519 long-term private key
    var atvIdentifier: Data
    var clientIdentifier: Data
}

/// Numbers as used by Apple's own TVRemoteCore (pyatv labels 15, 16, 18 and 19 differently).
enum HIDCommand: UInt64 {
    case up = 1, down, left, right, menu, select, home, volumeUp, volumeDown, siri
    case screensaver, sleep, wake, playPause, pageUp, pageDown, guide, mute, power
}

/// Implements the bits of Apple's Companion protocol needed to act as a remote:
/// HAP pair-setup (PIN pairing), pair-verify, session start and HID button events.
actor CompanionClient {
    private let connection: CompanionConnection
    private var xid = UInt64.random(in: 0..<0xFFFF)
    private var pending: [UInt64: CheckedContinuation<OPACK, Error>] = [:]
    private var readerTask: Task<Void, Never>?
    private var remoteSessionStarted = false
    private var hasAnswered = false
    private var disconnectHandler: (@Sendable () -> Void)?

    // Pair-setup state
    private let signingKey = Curve25519.Signing.PrivateKey()
    private let pairingID = Data(UUID().uuidString.utf8)
    private var setupSalt = Data()
    private var setupServerKey = Data()

    init(endpoint: NWEndpoint) {
        connection = CompanionConnection(endpoint: endpoint)
    }

    func onDisconnect(_ handler: @escaping @Sendable () -> Void) {
        disconnectHandler = handler
    }

    func open() async throws {
        try await connection.open()
    }

    func close() async {
        readerTask?.cancel()
        await connection.close()
        failPending(CompanionError("Disconnected"))
    }

    // MARK: - Pairing frames (unencrypted, request/response)

    private static let pinPairing: (String, OPACK) = ("_pwTy", .int(1))

    private func exchange(_ type: FrameType, _ items: [(TLV8.Tag, Data)],
                          _ extra: (String, OPACK)? = nil) async throws -> [UInt8: Data] {
        let content = [("_pd", .data(TLV8.encode(items)))] + (extra.map { [$0] } ?? [])
        try await connection.send(type, OPACK.dict(content).encoded())
        let (_, payload) = try await connection.receive()
        let message = try OPACK.decode(payload)
        guard let pd = message["_pd"]?.dataValue else {
            throw CompanionError("Unexpected pairing response from Apple TV")
        }
        let tlv = TLV8.decode(pd)
        if let err = tlv[.error], let code = err.first {
            switch code {
            case 2: throw CompanionError("Wrong code — try again")
            case 3: throw CompanionError("Apple TV asked to back off; wait a moment and retry")
            case 5: throw CompanionError("Too many attempts")
            case 6: throw CompanionError("Apple TV is busy pairing with another device")
            default: throw CompanionError("Pairing failed (error \(code))")
            }
        }
        return tlv
    }

    private static func fixedNonce(_ s: String) throws -> ChaChaPoly.Nonce {
        try ChaChaPoly.Nonce(data: Data(count: 4) + Data(s.utf8))
    }

    private static func hkdf(_ ikm: Data, salt: String, info: String) -> SymmetricKey {
        HKDF<SHA512>.deriveKey(inputKeyMaterial: SymmetricKey(data: ikm),
                               salt: Data(salt.utf8), info: Data(info.utf8), outputByteCount: 32)
    }

    private static func encrypt(_ data: Data, key: SymmetricKey, nonce: String) throws -> Data {
        let box = try ChaChaPoly.seal(data, using: key, nonce: fixedNonce(nonce))
        return box.ciphertext + box.tag
    }

    private static func decrypt(_ data: Data, key: SymmetricKey, nonce: String) throws -> Data {
        guard data.count >= 16 else { throw CompanionError("Bad encrypted payload") }
        let box = try ChaChaPoly.SealedBox(nonce: fixedNonce(nonce),
                                           ciphertext: data.prefix(data.count - 16),
                                           tag: data.suffix(16))
        return try ChaChaPoly.open(box, using: key)
    }

    /// Step 1: asks the Apple TV to show a PIN on screen.
    func beginPairing() async throws {
        let tlv = try await exchange(.psStart, [(.method, Data([0])), (.seqNo, Data([1]))], Self.pinPairing)
        guard let salt = tlv[.salt], let pk = tlv[.publicKey] else {
            throw CompanionError("Apple TV did not start pairing")
        }
        setupSalt = salt
        setupServerKey = pk
    }

    /// Step 2: completes pairing with the PIN shown on the TV.
    func finishPairing(pin: String, deviceName: String) async throws -> PairingCredentials {
        let srp = SRPClient()
        let result = try srp.process(pin: pin, salt: setupSalt, serverPublicKey: setupServerKey)

        let m4 = try await exchange(.psNext, [
            (.seqNo, Data([3])), (.publicKey, result.publicKey), (.proof, result.proof),
        ], Self.pinPairing)
        guard m4[.proof] == result.expectedServerProof else {
            throw CompanionError("Wrong code — try again")
        }

        let controllerX = Self.hkdf(result.sessionKey, salt: "Pair-Setup-Controller-Sign-Salt",
                                    info: "Pair-Setup-Controller-Sign-Info")
        let sessionKey = Self.hkdf(result.sessionKey, salt: "Pair-Setup-Encrypt-Salt", info: "Pair-Setup-Encrypt-Info")
        let ltpk = signingKey.publicKey.rawRepresentation
        let deviceInfo = controllerX.withUnsafeBytes { Data($0) } + pairingID + ltpk
        let signature = try signingKey.signature(for: deviceInfo)
        let subTLV = TLV8.encode([
            (.identifier, pairingID),
            (.publicKey, ltpk),
            (.signature, signature),
            (.name, OPACK.dict([("name", .string(deviceName))]).encoded()),
        ])
        let m6 = try await exchange(.psNext, [
            (.seqNo, Data([5])), (.encryptedData, try Self.encrypt(subTLV, key: sessionKey, nonce: "PS-Msg05")),
        ], Self.pinPairing)
        guard let encrypted = m6[.encryptedData] else { throw CompanionError("Pairing failed (no M6)") }
        let inner = TLV8.decode(try Self.decrypt(encrypted, key: sessionKey, nonce: "PS-Msg06"))
        guard let atvID = inner[.identifier], let atvPK = inner[.publicKey] else {
            throw CompanionError("Pairing failed (bad M6)")
        }
        return PairingCredentials(atvPublicKey: atvPK,
                                  clientSecretKey: signingKey.rawRepresentation,
                                  atvIdentifier: atvID,
                                  clientIdentifier: pairingID)
    }

    // MARK: - Pair-verify + session

    func verify(_ creds: PairingCredentials) async throws {
        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        let ourPub = ephemeral.publicKey.rawRepresentation

        let m2 = try await exchange(.pvStart, [(.seqNo, Data([1])), (.publicKey, ourPub)], ("_auTy", .int(4)))
        guard let serverPub = m2[.publicKey], let encrypted = m2[.encryptedData] else {
            throw CompanionError("Apple TV rejected verification — try pairing again")
        }
        let shared = try ephemeral.sharedSecretFromKeyAgreement(
            with: Curve25519.KeyAgreement.PublicKey(rawRepresentation: serverPub))
        let sharedData = shared.withUnsafeBytes { Data($0) }
        let key = Self.hkdf(sharedData, salt: "Pair-Verify-Encrypt-Salt", info: "Pair-Verify-Encrypt-Info")

        let inner = TLV8.decode(try Self.decrypt(encrypted, key: key, nonce: "PV-Msg02"))
        guard let identifier = inner[.identifier], let signature = inner[.signature],
              identifier == creds.atvIdentifier else {
            throw CompanionError("Apple TV identity mismatch — try pairing again")
        }
        let atvKey = try Curve25519.Signing.PublicKey(rawRepresentation: creds.atvPublicKey)
        guard atvKey.isValidSignature(signature, for: serverPub + identifier + ourPub) else {
            throw CompanionError("Apple TV signature invalid — try pairing again")
        }

        let ltsk = try Curve25519.Signing.PrivateKey(rawRepresentation: creds.clientSecretKey)
        let ourSig = try ltsk.signature(for: ourPub + creds.clientIdentifier + serverPub)
        let m3 = TLV8.encode([(.identifier, creds.clientIdentifier), (.signature, ourSig)])
        _ = try await exchange(.pvNext, [
            (.seqNo, Data([3])), (.encryptedData, try Self.encrypt(m3, key: key, nonce: "PV-Msg03")),
        ])

        await connection.enableEncryption(
            output: Self.hkdf(sharedData, salt: "", info: "ClientEncrypt-main"),
            input: Self.hkdf(sharedData, salt: "", info: "ServerEncrypt-main"))
        startReader()
    }

    func startSession(deviceName: String) async throws {
        _ = try await request("_systemInfo", .dict([
            ("_bf", .int(0)),
            ("_cf", .int(512)),
            ("_clFl", .int(128)),
            ("_i", .string("cafecafecafe")),
            ("_idsID", .string(UUID().uuidString)),
            ("_pubID", .string("FF:70:79:61:74:76")),
            ("_sf", .int(256)),
            ("_sv", .string("170.18")),
            ("model", .string("iPhone14,3")),
            ("name", .string(deviceName)),
        ]))
        _ = try await request("_sessionStart", .dict([
            ("_srvT", .string("com.apple.tvremoteservices")),
            ("_sid", .int(UInt64(UInt32.random(in: 1...UInt32.max)))),
        ]))
    }

    enum ButtonState: UInt64 { case down = 1, up = 2 }

    func hid(_ command: HIDCommand, _ state: ButtonState) async throws {
        let content = OPACK.dict([("_hBtS", .int(state.rawValue)), ("_hidC", .int(command.rawValue))])
        try await sendMessage("_hidC", content, xid: nextXID())
    }

    /// Whether the Apple TV is asleep. Throws if it doesn't say.
    func isAsleep() async throws -> Bool {
        if !remoteSessionStarted {
            // Newer tvOS ignores FetchAttentionState until this session exists; older versions
            // don't know the message, so a failure here is fine.
            _ = try? await request("TVRCSessionStart", .dict([("ProtocolVersionKey", .string("1.2"))]), timeout: 2)
            remoteSessionStarted = true
        }
        let response = try await request("FetchAttentionState", .dict([OPACK.Pair]()), timeout: 2)
        // 1 = asleep, 2 = screensaver, 3 = awake, 4 = idle
        guard let state = response["_c"]?["state"]?.intValue, (1...4).contains(state) else {
            throw CompanionError("Apple TV did not report its power state")
        }
        return state == 1
    }

    /// False if an Apple TV that used to answer has gone quiet, i.e. the connection is stale.
    func isAlive() async -> Bool {
        if (try? await isAsleep()) != nil {
            hasAnswered = true
            return true
        }
        return !hasAnswered  // some versions never answer; that's not a dead connection
    }

    // MARK: - Encrypted OPACK messaging

    private func nextXID() -> UInt64 {
        xid += 1
        return xid
    }

    private func sendMessage(_ identifier: String, _ content: OPACK, xid: UInt64) async throws {
        let message = OPACK.dict([
            ("_i", .string(identifier)),
            ("_x", .int(xid)),
            ("_t", .int(2)),
            ("_c", content),
        ])
        try await connection.send(.eOPACK, message.encoded())
    }

    private func request(_ identifier: String, _ content: OPACK, timeout: TimeInterval = 5) async throws -> OPACK {
        let x = nextXID()
        let response: OPACK = try await withCheckedThrowingContinuation { cont in
            pending[x] = cont
            Task {
                do {
                    try await self.sendMessage(identifier, content, xid: x)
                } catch {
                    self.resolve(x, .failure(error))
                }
                try? await Task.sleep(for: .seconds(timeout))
                self.resolve(x, .failure(CompanionError("Apple TV did not respond to \(identifier)")))
            }
        }
        if let em = response["_em"]?.stringValue {
            throw CompanionError("\(identifier) failed: \(em)")
        }
        return response
    }

    private func resolve(_ x: UInt64, _ result: Result<OPACK, Error>) {
        pending.removeValue(forKey: x)?.resume(with: result)
    }

    private func failPending(_ error: Error) {
        let all = pending
        pending.removeAll()
        all.values.forEach { $0.resume(throwing: error) }
    }

    private func startReader() {
        readerTask = Task { [connection] in
            do {
                while !Task.isCancelled {
                    let (type, payload) = try await connection.receive()
                    guard type == .eOPACK, let message = try? OPACK.decode(payload) else { continue }
                    self.handle(message)
                }
            } catch {
                self.readerFailed(error)
            }
        }
    }

    private func handle(_ message: OPACK) {
        guard message["_t"]?.intValue == 3, let x = message["_x"]?.intValue else { return }
        resolve(x, .success(message))
    }

    private func readerFailed(_ error: Error) {
        failPending(error)
        disconnectHandler?()
    }
}
