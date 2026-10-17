import CoreGraphics
import Foundation

// The vision model's choice for one snapshot: what to frame and where it should sit. Boxes are
// normalized to the snapshot, which is the visible part of the frame, with a top-left origin.
struct FramingPlan: Codable, Sendable, Equatable {
    struct Box: Codable, Sendable, Equatable {
        let x: Double
        let y: Double
        let width: Double
        let height: Double
        var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
    }
    let subject: String?
    let subjectBox: Box?
    let target: Box?
    let isMock: Bool
}

struct FramingService: Sendable {
    let baseURL: URL

    func plan(jpeg: Data) async throws -> FramingPlan {
        struct Payload: Encodable { let imageBase64: String }
        var request = URLRequest(url: baseURL.appendingPathComponent("v1/frame"))
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Payload(imageBase64: jpeg.base64EncodedString()))
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw CoachingError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw CoachingError.server(http.statusCode) }
        return try JSONDecoder().decode(FramingPlan.self, from: data)
    }
}
