import Foundation
import Vapor

struct CoachingRequest: Content { let imageBase64: String }
struct CoachingTip: Content { let category: String; let instruction: String }
struct CoachingResponse: Content { let tips: [CoachingTip]; let isMock: Bool }

protocol CoachingProvider: Sendable {
    var name: String { get }
    func coach(jpeg: Data) async throws -> CoachingResponse
    func frame(jpeg: Data) async throws -> FramingPlan
}

extension CoachingProvider {
    var name: String { "custom" }
    func frame(jpeg: Data) async throws -> FramingPlan { throw CoachingProviderError.unavailable }
}

struct MockCoachingProvider: CoachingProvider {
    let name = "mock"
    func coach(jpeg: Data) async throws -> CoachingResponse {
        CoachingResponse(tips: [
            .init(category: "Framing", instruction: "Check the edges of your frame for distracting objects."),
            .init(category: "Background", instruction: "Try a small step sideways to find a cleaner background."),
            .init(category: "Steadiness", instruction: "Hold your phone with both hands and pause before tapping the shutter.")
        ], isMock: true)
    }

    // A fixed plan for development: a subject near the middle, moved to the left third and closer.
    func frame(jpeg: Data) async throws -> FramingPlan {
        FramingPlan(subject: "subject", subjectBox: .init(x: 0.4, y: 0.4, width: 0.2, height: 0.25),
                    target: .init(x: 0.18, y: 0.3, width: 0.3, height: 0.375), isMock: true)
    }
}
