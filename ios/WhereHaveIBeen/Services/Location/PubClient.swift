import Foundation

enum PubError: Error, Sendable, Equatable, LocalizedError {
    case unauthorized
    case unexpectedStatus(Int)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .unauthorized: "Wrong username or password"
        case .unexpectedStatus(let code): "Server returned \(code)"
        case .network(let detail): detail
        }
    }
}

/// Posts one message to the recorder's HTTP endpoint the way OwnTracks does in
/// HTTP mode (`Connection.sendHTTP`). The server's ForwardAuth pins `X-Limit-U`
/// to the authenticated account, so only `X-Limit-D` picks anything.
struct PubClient: Sendable {
    static let path = "/pub"

    var baseURL: URL
    var session: URLSession

    init(baseURL: URL = APIClient.productionBaseURL, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    func request(for message: OwnTracksMessage, device: String, credentials: Credentials) throws -> URLRequest {
        var request = URLRequest(url: baseURL.appending(path: Self.path))
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(message)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(credentials.basicAuthorizationValue, forHTTPHeaderField: "Authorization")
        request.setValue(credentials.username.lowercased(), forHTTPHeaderField: "X-Limit-U")
        request.setValue(device, forHTTPHeaderField: "X-Limit-D")
        return request
    }

    func send(_ message: OwnTracksMessage, device: String, credentials: Credentials) async throws {
        let request = try request(for: message, device: device, credentials: credentials)
        let response: URLResponse
        do {
            (_, response) = try await session.data(for: request)
        } catch {
            throw PubError.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw PubError.network("Not an HTTP response") }
        switch http.statusCode {
        case 200...299: return
        case 401, 403: throw PubError.unauthorized
        default: throw PubError.unexpectedStatus(http.statusCode)
        }
    }
}
