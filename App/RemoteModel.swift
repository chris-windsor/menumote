import Foundation
import Network
import Security

@MainActor
final class RemoteModel: ObservableObject {
    enum Status: Equatable {
        case searching
        case needsPairing
        case awaitingPIN
        case connecting
        case connected
        case disconnected
        case failed(String)
    }

    @Published private(set) var devices: [AppleTV] = []
    @Published private(set) var status: Status = .searching
    @Published private(set) var busy = false
    /// Something the user needs to know about; nil whenever things just work.
    @Published private(set) var problem: String?
    @Published var selectedID: String? {
        didSet {
            guard selectedID != oldValue else { return }
            UserDefaults.standard.set(selectedID, forKey: Self.selectionKey)
            problem = nil
            guard !selectingQuietly else { return }
            endPairing()
            Task { await resetClient(); await connectIfPossible() }
        }
    }
    private var selectingQuietly = false

    /// The Apple TV being paired, from asking for a code until it's paired or cancelled.
    @Published private(set) var pairingDevice: AppleTV?
    /// Goes up whenever pairing starts or ends, so a superseded attempt can tell it's stale.
    private var pairingAttempt = 0
    /// What to go back to if pairing is cancelled.
    private var selectionBeforePairing: String?

    /// True until some Apple TV has been paired; after that, pairing another only needs its code.
    var needsSetup: Bool { !CredentialStore.hasAny }

    func isPaired(_ device: AppleTV) -> Bool { CredentialStore.load(device.id) != nil }

    /// Whether the selected Apple TV is on the network and paired.
    var isPaired: Bool { selectedDevice.map(isPaired) ?? false }

    var selectedDevice: AppleTV? { devices.first { $0.id == selectedID } }

    /// The selected Apple TV's name, even while it isn't visible on the network.
    var selectedName: String? {
        selectedDevice?.name ?? selectedID.flatMap { UserDefaults.standard.string(forKey: Self.nameKey($0)) }
    }

    /// Whether the selected Apple TV is paired. It may not be on the network right now.
    private var hasSelectedCredentials: Bool { selectedID.map { CredentialStore.load($0) != nil } ?? false }

    private static let selectionKey = "selectedDevice"
    private static func nameKey(_ id: String) -> String { "name-\(id)" }

    private enum Action {
        case button(HIDCommand, CompanionClient.ButtonState)
        case togglePower
    }

    private let browser = DeviceBrowser()
    private var client: CompanionClient?
    private var pairingClient: CompanionClient?
    private var connecting: (id: String, task: Task<Bool, Never>)?
    private var keepConnectedTask: Task<Void, Never>?
    private var actions: AsyncStream<Action>.Continuation?
    private let deviceName = Host.current().localizedName ?? "Mac"

    init() {}

    func start() {
        selectedID = UserDefaults.standard.string(forKey: Self.selectionKey)
        browser.onChange = { [weak self] devices in
            Task { @MainActor in self?.update(devices) }
        }
        browser.start()

        let (stream, continuation) = AsyncStream.makeStream(of: Action.self)
        actions = continuation
        Task { [weak self] in
            for await action in stream {
                await self?.perform(action)
            }
        }
    }

    private func update(_ found: [AppleTV]) {
        devices = found
        for device in found { UserDefaults.standard.set(device.name, forKey: Self.nameKey(device.id)) }
        // Keep a remembered device even if it's temporarily missing; otherwise pick the first.
        if selectedID == nil, let first = found.first { selectedID = first.id }
        if status == .searching || client == nil { Task { await connectIfPossible() } }
    }

    // MARK: Connection

    /// While the remote is open, connects, notices dropped or stale connections and reconnects.
    /// It only speaks up if that keeps failing.
    func remoteDidOpen() {
        keepConnectedTask?.cancel()
        problem = nil
        keepConnectedTask = Task {
            var failures = 0
            while !Task.isCancelled {
                if await connectIfPossible() {
                    failures = 0
                    if let client, await !client.isAlive() {
                        await client.close()
                        clientDropped(client)
                        continue
                    }
                    try? await Task.sleep(for: .seconds(5))
                } else {
                    let expected = pairingDevice == nil && hasSelectedCredentials
                    failures = expected ? failures + 1 : 0
                    if failures >= 3, !Task.isCancelled {
                        problem = "Can't reach \(selectedName ?? "your Apple TV"). Check that it's plugged in and on the same network."
                    }
                    try? await Task.sleep(for: .seconds(1.5))
                }
            }
        }
    }

    func remoteDidClose() {
        keepConnectedTask?.cancel()
        keepConnectedTask = nil
    }

    @discardableResult
    func connectIfPossible() async -> Bool {
        if pairingDevice != nil { return false }
        if status == .connected, client != nil { return true }
        guard let device = selectedDevice else {
            status = devices.isEmpty ? .searching : status
            return false
        }
        guard let creds = CredentialStore.load(device.id) else {
            status = .needsPairing
            return false
        }
        if let (id, task) = connecting {
            let ok = await task.value
            // That may have been for the previously selected Apple TV.
            return id == selectedID ? ok : await connectIfPossible()
        }
        let task = Task {
            defer { connecting = nil }
            return await connect(to: device, creds)
        }
        connecting = (device.id, task)
        return await task.value
    }

    private func connect(to device: AppleTV, _ creds: PairingCredentials) async -> Bool {
        // The user can pick another Apple TV, or start pairing, while this one connects.
        var isCurrent: Bool { selectedID == device.id && pairingDevice == nil }
        status = .connecting
        let client = CompanionClient(endpoint: device.endpoint)
        do {
            try await client.open()
            try await client.verify(creds)
            try await client.startSession(deviceName: deviceName)
            await client.onDisconnect { [weak self, weak client] in
                Task { @MainActor in
                    if let client { self?.clientDropped(client) }
                }
            }
            guard isCurrent else {
                await client.close()
                return false
            }
            self.client = client
            status = .connected
            problem = nil
            return true
        } catch {
            await client.close()
            if isCurrent { status = .failed(error.localizedDescription) }
            return false
        }
    }

    private func clientDropped(_ dropped: CompanionClient) {
        guard client === dropped else { return }
        client = nil
        if status == .connected { status = .disconnected }
    }

    private func resetClient() async {
        let old = [client, pairingClient]
        client = nil
        pairingClient = nil
        status = selectedDevice == nil ? .searching : .disconnected
        for client in old { await client?.close() }
    }

    // MARK: Buttons

    func press(_ command: HIDCommand) {
        buttonDown(command)
        buttonUp(command)
    }

    func buttonDown(_ command: HIDCommand) { actions?.yield(.button(command, .down)) }
    func buttonUp(_ command: HIDCommand) { actions?.yield(.button(command, .up)) }

    /// Wakes the Apple TV if it's asleep, otherwise puts it to sleep.
    func togglePower() { actions?.yield(.togglePower) }

    private func perform(_ action: Action) async {
        for attempt in 0..<2 {
            guard await connectIfPossible(), let client else { return }
            do {
                switch action {
                case .button(let command, let state):
                    try await client.hid(command, state)
                case .togglePower:
                    let asleep: Bool
                    do {
                        asleep = try await client.isAsleep()
                    } catch {
                        // First time, reconnect in case the connection went stale. If it still
                        // won't say, wake: that's harmless when the Apple TV is already on.
                        if attempt == 0 { throw error }
                        asleep = true
                    }
                    let command: HIDCommand = asleep ? .wake : .sleep
                    try await client.hid(command, .down)
                    try await client.hid(command, .up)
                }
                return
            } catch {
                await client.close()
                self.client = nil
                status = .disconnected
                if attempt == 1 { status = .failed(error.localizedDescription) }
            }
        }
    }

    // MARK: Pairing

    /// Switches to `device`, asking for its code first if it's new and setup has been done before.
    func choose(_ device: AppleTV) {
        guard device.id != pairingDevice?.id else { return }
        if isPaired(device) || needsSetup {
            selectedID = device.id
        } else {
            beginPairing(with: device)
        }
    }

    /// Selects `device` and asks it to show a pairing code.
    func beginPairing(with device: AppleTV) {
        if pairingDevice == nil { selectionBeforePairing = selectedID }
        pairingDevice = device
        pairingAttempt += 1
        let attempt = pairingAttempt
        selectQuietly(device.id)
        busy = true
        Task {
            await resetClient()
            guard attempt == pairingAttempt else { return }
            status = .connecting
            let c = CompanionClient(endpoint: device.endpoint)
            pairingClient = c
            do {
                try await c.open()
                try await c.beginPairing()
                guard attempt == pairingAttempt else { return await c.close() }
                status = .awaitingPIN
            } catch {
                await c.close()
                guard attempt == pairingAttempt else { return }
                pairingClient = nil
                status = .failed(error.localizedDescription)
            }
            busy = false
        }
    }

    func submitPIN(_ pin: String) {
        guard let device = pairingDevice, let c = pairingClient else { return }
        let attempt = pairingAttempt
        busy = true
        Task {
            do {
                let creds = try await c.finishPairing(pin: pin, deviceName: deviceName)
                await c.close()
                guard attempt == pairingAttempt else { return }
                let saved = CredentialStore.save(creds, for: device.id)
                guard saved == errSecSuccess else {
                    throw CompanionError("Paired, but couldn't save keys to the Keychain (\(saved))")
                }
                endPairing()
                status = .disconnected
                await connectIfPossible()
            } catch {
                await c.close()
                guard attempt == pairingAttempt else { return }
                pairingClient = nil
                busy = false
                status = .failed(error.localizedDescription)
            }
        }
    }

    /// Stops pairing and goes back to the Apple TV that was selected before, if it's paired.
    func cancelPairing() {
        guard pairingDevice != nil else { return }
        let previous = selectionBeforePairing
        endPairing()
        if let previous, CredentialStore.load(previous) != nil { selectQuietly(previous) }
        Task { await resetClient(); await connectIfPossible() }
    }

    /// Changes the selection without dropping the pairing in progress or connecting.
    private func selectQuietly(_ id: String?) {
        selectingQuietly = true
        selectedID = id
        selectingQuietly = false
    }

    private func endPairing() {
        pairingAttempt += 1
        pairingDevice = nil
        selectionBeforePairing = nil
        busy = false
    }

    func unpair() {
        guard let device = selectedDevice else { return }
        CredentialStore.delete(device.id)
        Task {
            await resetClient()
            status = .needsPairing
        }
    }

    #if DEBUG
    /// Static model for snapshot rendering; never touches the network.
    init(previewDevices: [AppleTV], selected: String?, status: Status,
         pairing: AppleTV? = nil, problem: String? = nil) {
        pairingDevice = pairing
        devices = previewDevices
        self.status = status
        selectQuietly(selected)
        self.problem = problem
    }
    #endif
}
