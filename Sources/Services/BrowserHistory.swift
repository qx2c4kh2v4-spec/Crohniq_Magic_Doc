import Foundation
#if FULL_EDITION
import CrohniqModules
#endif

struct BrowserVisit: Identifiable {
    let url: URL
    let title: String
    let visitedAt: Date
    var id: String { "\(url.absoluteString)|\(visitedAt.timeIntervalSince1970)" }
}

#if FULL_EDITION
/// Safari and Firefox history via the CrohniqModules package (full edition only).
enum BrowserHistory {
    static func load(bundleID: String, limit: Int = 10) -> (visits: [BrowserVisit], error: String?) {
        let result = BrowserHistoryReader.visits(bundleID: bundleID, limit: limit)
        return (result.visits.map { BrowserVisit(url: $0.url, title: $0.title, visitedAt: $0.visitedAt) }, result.error)
    }
}
#else
enum BrowserHistory {
    static func load(bundleID: String, limit: Int = 10) -> (visits: [BrowserVisit], error: String?) { ([], nil) }
}
#endif
