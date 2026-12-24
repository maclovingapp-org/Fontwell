import Foundation

/// Minimal network abstraction so cloud sources can be tested with a mocked network layer.
protocol HTTPClient: Sendable {
    func get(_ url: URL, headers: [String: String]) async throws -> (Data, HTTPURLResponse)
}

enum NetworkError: LocalizedError {
    case disallowedHost(String)
    case badStatus(Int)
    case tooLarge
    case offline
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .disallowedHost(let host): String(localized: "Fontwell refused to contact an unexpected host (\(host)).")
        case .badStatus(let code): String(localized: "The server responded with status \(code).")
        case .tooLarge: String(localized: "The download was larger than expected and was stopped.")
        case .offline: String(localized: "You appear to be offline. Cached data is shown.")
        case .invalidResponse: String(localized: "The server returned data Fontwell couldn't read.")
        }
    }
}

/// URLSession-backed client restricted to an allow-list of HTTPS hosts and a size limit.
struct URLSessionHTTPClient: HTTPClient {
    var allowedHosts: Set<String>
    var maxBytes: Int = 40 * 1024 * 1024
    var session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        configuration.httpAdditionalHeaders = ["User-Agent": "Fontwell/1.0 (Macintosh)"]
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    func get(_ url: URL, headers: [String: String] = [:]) async throws -> (Data, HTTPURLResponse) {
        guard url.scheme == "https", let host = url.host, allowedHosts.contains(host) else {
            throw NetworkError.disallowedHost(url.host ?? "?")
        }
        var request = URLRequest(url: url)
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        do {
            let loader = BoundedLoader(allowedHosts: allowedHosts, maxBytes: maxBytes)
            let (data, response) = try await loader.load(request, in: session)
            guard let http = response as? HTTPURLResponse else { throw NetworkError.invalidResponse }
            guard (200..<300).contains(http.statusCode) else { throw NetworkError.badStatus(http.statusCode) }
            return (data, http)
        } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .timedOut].contains(error.code) {
            throw NetworkError.offline
        }
    }
}

/// Loads one response, following redirects only to allowed hosts and stopping as soon as the body
/// passes the size limit, so an oversized answer is never held in memory.
private final class BoundedLoader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let allowedHosts: Set<String>
    private let maxBytes: Int
    private let lock = NSLock()
    private var continuation: CheckedContinuation<(Data, URLResponse?), Error>?
    private var body = Data()
    private var failure: Error?

    init(allowedHosts: Set<String>, maxBytes: Int) {
        self.allowedHosts = allowedHosts
        self.maxBytes = maxBytes
    }

    func load(_ request: URLRequest, in session: URLSession) async throws -> (Data, URLResponse?) {
        let task = session.dataTask(with: request)
        task.delegate = self
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.withLock { self.continuation = continuation }
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        if request.url?.scheme == "https", let host = request.url?.host, allowedHosts.contains(host) {
            completionHandler(request)
        } else {
            lock.withLock { failure = NetworkError.disallowedHost(request.url?.host ?? "?") }
            completionHandler(nil)
            task.cancel()
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let tooLarge = response.expectedContentLength > Int64(maxBytes)
        if tooLarge { lock.withLock { failure = failure ?? NetworkError.tooLarge } }
        completionHandler(tooLarge ? .cancel : .allow)
        if tooLarge { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let tooLarge = lock.withLock { () -> Bool in
            guard failure == nil else { return false }
            guard body.count + data.count <= maxBytes else {
                failure = NetworkError.tooLarge
                body = Data()
                return true
            }
            body.append(data)
            return false
        }
        if tooLarge { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let (waiting, failure, body) = lock.withLock { () -> (CheckedContinuation<(Data, URLResponse?), Error>?, Error?, Data) in
            defer { continuation = nil }
            return (continuation, self.failure ?? error, self.body)
        }
        if let failure {
            waiting?.resume(throwing: failure)
        } else {
            waiting?.resume(returning: (body, task.response))
        }
    }
}
