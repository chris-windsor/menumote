#if DEBUG
import AppKit
import Network
import SwiftUI

/// Debug-only: `MENUMOTE_SNAPSHOTS=/some/dir MenuMote` renders every screen to PNGs and quits.
@MainActor
enum Snapshots {
    private static let devices = [
        AppleTV(id: "1", name: "Living Room TV", model: "AppleTV11,1", endpoint: .hostPort(host: "localhost", port: 1)),
        AppleTV(id: "2", name: "Loft TV", model: "AppleTV14,1", endpoint: .hostPort(host: "localhost", port: 1)),
        AppleTV(id: "3", name: "Main Bedroom TV", model: "AppleTV6,2", endpoint: .hostPort(host: "localhost", port: 1)),
    ]

    private static func model(_ status: RemoteModel.Status, devices: [AppleTV]? = nil) -> RemoteModel {
        let devices = devices ?? Self.devices
        return RemoteModel(previewDevices: devices, selected: devices.first?.id, status: status)
    }

    static func render(to dir: String) {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let tv = devices[0]
        let setups: [(String, SetupView.Step, RemoteModel, String, NSAppearance.Name)] = [
            ("setup-1-choose", .chooseTV, model(.needsPairing), "", .darkAqua),
            ("setup-1-choose-light", .chooseTV, model(.needsPairing), "", .aqua),
            ("setup-1-searching", .chooseTV, model(.searching, devices: []), "", .darkAqua),
            ("setup-2-waiting", .enterCode, model(.connecting), "", .darkAqua),
            ("setup-2-code", .enterCode, model(.awaitingPIN), "38", .darkAqua),
            ("setup-2-error", .enterCode, model(.failed("Wrong code — try again")), "", .darkAqua),
            ("setup-3-done", .done, model(.connected), "", .darkAqua),
        ]
        for (name, step, m, pin, look) in setups {
            let view = SetupView(step: step, device: tv, pin: pin, onDone: {})
                .environmentObject(m)
                .background(Color(nsColor: .windowBackgroundColor))
            write(view, appearance: look, to: "\(dir)/\(name).png")
        }
        let popovers: [(String, RemoteModel)] = [
            ("popover-remote", model(.connected)),
            ("popover-problem", RemoteModel(previewDevices: devices, selected: "1", status: .failed(""),
                                            problem: "Can't reach Living Room TV. Check that it's plugged in and on the same network.")),
            ("popover-setup-prompt", model(.needsPairing)),
            ("popover-pairing", RemoteModel(previewDevices: devices, selected: "2", status: .awaitingPIN, pairing: devices[1])),
            ("popover-pairing-error", RemoteModel(previewDevices: devices, selected: "2",
                                                  status: .failed("Wrong code — try again"), pairing: devices[1])),
            ("popover-searching", model(.searching, devices: [])),
        ]
        for (name, m) in popovers {
            let view = RemoteView().environmentObject(m).fixedSize()
                .background(LinearGradient(colors: [Color(nsColor: RemoteStyle.bodyTop), Color(nsColor: RemoteStyle.bodyBottom)],
                                           startPoint: .top, endPoint: .bottom))
            write(view, appearance: .aqua, to: "\(dir)/\(name).png")
        }
    }

    private static func write<V: View>(_ view: V, appearance: NSAppearance.Name, to path: String) {
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        window.orderFrontRegardless()
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))  // let SwiftUI settle animations
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        window.orderOut(nil)
    }
}
#endif
