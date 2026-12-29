import Foundation
import Network

struct AppleTV: Identifiable, Hashable {
    let id: String
    let name: String
    let model: String
    let endpoint: NWEndpoint

    /// Marketing name for the rpMd model identifier.
    var modelName: String {
        switch model {
        case "AppleTV5,3": "Apple TV HD"
        case "AppleTV6,2": "Apple TV 4K"
        case "AppleTV11,1": "Apple TV 4K (2nd generation)"
        case "AppleTV14,1": "Apple TV 4K (3rd generation)"
        default: "Apple TV"
        }
    }
}

/// Finds Apple TVs advertising the Companion Link service via Bonjour.
final class DeviceBrowser {
    private var browser: NWBrowser?
    var onChange: (([AppleTV]) -> Void)?

    func start() {
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_companion-link._tcp", domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            var byID: [String: AppleTV] = [:]
            for result in results {
                guard case .service(let name, _, _, _) = result.endpoint,
                      case .bonjour(let txt) = result.metadata,
                      let model = txt["rpMd"], model.hasPrefix("AppleTV") else { continue }
                let id = txt["rpMRtID"] ?? name
                if byID[id] == nil {
                    byID[id] = AppleTV(id: id, name: name, model: model, endpoint: result.endpoint)
                }
            }
            let devices = byID.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            self?.onChange?(devices)
        }
        browser.start(queue: .main)
        self.browser = browser
    }
}
