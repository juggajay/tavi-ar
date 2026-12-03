import Foundation
import Combine
import AlignKit

@MainActor
final class Diagnostics: ObservableObject {
    struct Event: Identifiable {
        let id = UUID()
        let at: String
        let event: String
        let detail: [String: String]
    }
    @Published private(set) var events: [Event] = []
    var endpoint: URL?
    private let session: URLSession
    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4
        config.timeoutIntervalForResource = 5
        config.urlCache = nil
        session = URLSession(configuration: config, delegate: HTTPSRedirectGuard(), delegateQueue: nil)
    }
    @discardableResult
    func record(_ name: String, _ detail: [String: String] = [:]) -> Event {
        let event = Event(at: ISO8601DateFormatter().string(from: Date()), event: name, detail: detail)
        events.append(event)
        if events.count > 200 { events.removeFirst(events.count - 200) }
        post(event)
        return event
    }
    func post(_ event: Event) {
        guard let endpoint, let body = try? JSONSerialization.data(withJSONObject: ["at": event.at, "event": event.event, "detail": event.detail]) else { return }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        // Best effort, one attempt, no retry; no URLs or keys go in event details.
        session.dataTask(with: request) { _, _, _ in }.resume()
    }
}

final class HTTPSRedirectGuard: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url, (try? SafeURL.validate(url)) != nil else { completionHandler(nil); return }
        completionHandler(request)
    }
}
