import Foundation

struct VisionHTTP: Sendable {
    private let send: @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    init(send: @escaping @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)) {
        self.send = send
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await send(request)
    }

    static let live: VisionHTTP = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 20
        let session = URLSession(configuration: configuration)
        return VisionHTTP { request in
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw CoachingProviderError.unavailable
            }
            return (data, http)
        }
    }()
}

func jsonRequest(url: URL, headers: [String: String], body: some Encodable) throws -> URLRequest {
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.timeoutInterval = 20
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    for (name, value) in headers {
        request.setValue(value, forHTTPHeaderField: name)
    }
    request.httpBody = try JSONEncoder().encode(body)
    return request
}

func requireSuccess(_ status: Int) throws {
    guard (200..<300).contains(status) else {
        throw CoachingProviderError.unavailable
    }
}
