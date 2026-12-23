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
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw NetworkError.invalidResponse }
            guard (200..<300).contains(http.statusCode) else { throw NetworkError.badStatus(http.statusCode) }
            guard data.count <= maxBytes else { throw NetworkError.tooLarge }
            return (data, http)
        } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .timedOut].contains(error.code) {
            throw NetworkError.offline
        }
    }
}
