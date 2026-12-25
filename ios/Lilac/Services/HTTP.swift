import Foundation

enum ServiceError: LocalizedError, Equatable {
    case signedOut(String)
    case rejected(String)
    case offline
    case server(String, Int)
    case unreadable(String)

    var errorDescription: String? {
        switch self {
        case .signedOut(let who): "\(who) sign-in expired. Reconnect it in Settings."
        case .rejected(let why): why
        case .offline: "No connection. Try again when you're online."
        case .server(let who, let code): "\(who) had a problem (\(code)). Try again in a bit."
        case .unreadable(let who): "\(who) sent something Lilac didn't understand."
        }
    }
}

enum HTTP {
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 30
        c.waitsForConnectivity = false
        return URLSession(configuration: c, delegate: SameHostOnly(), delegateQueue: nil)
    }()

    /// Keys, tokens and passwords only ever go to the server they were meant for, even if it answers with a redirect elsewhere.
    private final class SameHostOnly: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            let first = task.originalRequest
            let secret = first?.value(forHTTPHeaderField: "Authorization") != nil || first?.httpMethod != "GET"
            let same = request.url?.host == first?.url?.host && request.url?.scheme == "https"
            completionHandler(secret && !same ? nil : request)
        }
    }

    static func request(_ method: String, _ url: URL, headers: [String: String] = [:], json: Data? = nil, timeout: TimeInterval = 30) -> URLRequest {
        var r = URLRequest(url: url, timeoutInterval: timeout)
        r.httpMethod = method
        r.httpBody = json
        if json != nil { r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        return r
    }

    static func send(_ r: URLRequest) async throws -> (Data, Int) {
        do {
            let (data, response) = try await session.data(for: r)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch is URLError {
            throw ServiceError.offline
        }
    }
}
