import Foundation

struct CoachingTip: Codable, Identifiable, Sendable {
    let category: String
    let instruction: String
    var id: String { category + instruction }
}

struct CoachingResponse: Codable, Sendable {
    let tips: [CoachingTip]
    let isMock: Bool

    func validated() throws -> Self {
        guard tips.count == 3,
              Set(tips.map(\.id)).count == 3,
              tips.allSatisfy({ !$0.category.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                  !$0.instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                  $0.instruction.count <= 240 }) else {
            throw CoachingError.invalidResponse
        }
        return self
    }
}

enum CoachingError: LocalizedError {
    case invalidResponse, server(Int)
    var errorDescription: String? {
        switch self {
        case .invalidResponse: return "The coach returned an unexpected response. Please try again."
        case .server: return "The coach is unavailable right now. You can still take a photo."
        }
    }
}

protocol CoachingService: Sendable {
    func coach(jpeg: Data) async throws -> CoachingResponse
}

struct MockCoachingService: CoachingService {
    func coach(jpeg: Data) async throws -> CoachingResponse {
        try await Task.sleep(for: .milliseconds(700))
        return CoachingResponse(tips: [
            .init(category: "Framing", instruction: "Check the edges of your frame for anything you want to leave out."),
            .init(category: "Background", instruction: "Try a small step sideways to find a cleaner background."),
            .init(category: "Steadiness", instruction: "Hold your phone with both hands and pause before tapping the shutter.")
        ], isMock: true)
    }
}

struct RemoteCoachingService: CoachingService {
    let baseURL: URL
    func coach(jpeg: Data) async throws -> CoachingResponse {
        struct Payload: Encodable { let imageBase64: String }
        var request = URLRequest(url: baseURL.appendingPathComponent("v1/coach"))
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Payload(imageBase64: jpeg.base64EncodedString()))
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw CoachingError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw CoachingError.server(http.statusCode) }
        return try JSONDecoder().decode(CoachingResponse.self, from: data).validated()
    }
}

enum AppConfiguration {
    // Set COACH_API_BASE_URL in the scheme's environment, or as a build setting to bake it into Info.plist
    // so it also applies when the app opens from the home screen.
    // Use HTTPS on a device. HTTP localhost is allowed for simulator development only.
    private static var backendURL: URL? {
        let value = ProcessInfo.processInfo.environment["COACH_API_BASE_URL"]
            ?? Bundle.main.object(forInfoDictionaryKey: "CoachAPIBaseURL") as? String
        guard let value, let url = URL(string: value), ["https", "http"].contains(url.scheme), url.host != nil else { return nil }
        return url
    }
    static var framingService: FramingService? { backendURL.map { FramingService(baseURL: $0) } }
    static var coachingService: any CoachingService {
        if let url = backendURL { return RemoteCoachingService(baseURL: url) }
        return MockCoachingService()
    }
    static var usesMock: Bool { backendURL == nil }
}
