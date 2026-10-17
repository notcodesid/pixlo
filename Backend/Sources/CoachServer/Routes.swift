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

private struct CoachingProviderKey: StorageKey {
    typealias Value = String
}

func configure(_ app: Application, provider: (any CoachingProvider)? = nil) throws {
    // Development server only: no public binding, image persistence, or request-body logging.
    app.http.server.configuration.hostname = "127.0.0.1"
    app.routes.defaultMaxBodySize = "3mb"
    let resolved = try provider ?? makeCoachingProvider()
    app.storage[CoachingProviderKey.self] = resolved.name
    let providerName = resolved.name
    app.get("health") { _ in ["status": "ok", "provider": providerName] }
    app.post("v1", "coach") { request async throws -> CoachingResponse in
        let jpeg = try submittedJPEG(request)
        let result: CoachingResponse
        do {
            result = try await resolved.coach(jpeg: jpeg)
        } catch {
            throw Abort(.badGateway, reason: "The coach is unavailable right now.")
        }
        guard result.tips.count == 3,
              Set(result.tips.map { $0.category + $0.instruction }).count == 3,
              result.tips.allSatisfy({ !$0.category.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                  !$0.instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.instruction.count <= 240 }) else {
            throw Abort(.badGateway, reason: "Invalid coaching response.")
        }
        return result
    }
    app.post("v1", "frame") { request async throws -> FramingPlan in
        let jpeg = try submittedJPEG(request)
        let plan: FramingPlan
        let started = ContinuousClock.now
        func took() -> String { String(format: "%.1f s, %d KB", started.duration(to: .now) / .seconds(1), jpeg.count / 1000) }
        do {
            plan = try await resolved.frame(jpeg: jpeg)
        } catch {
            // Vendor timeouts and transport errors count as an unavailable model too.
            request.logger.warning("Framing model failed after \(took()): \(error)")
            throw Abort(.badGateway, reason: "The framing model is unavailable right now.")
        }
        // Only the subject's name, timing and size, never the image, so a session's framing can be followed in the log.
        request.logger.info("Framing plan: \(plan.subject ?? "nothing to frame")\(plan.isValid ? "" : " (invalid)") in \(took())")
        guard plan.isValid else { throw Abort(.badGateway, reason: "Invalid framing response.") }
        return plan
    }
}

private func submittedJPEG(_ request: Request) throws -> Data {
    let payload = try request.content.decode(CoachingRequest.self)
    guard let jpeg = Data(base64Encoded: payload.imageBase64),
          jpeg.count <= 2_000_000, jpeg.count >= 4,
          jpeg.starts(with: [0xff, 0xd8, 0xff]), jpeg.suffix(2) == Data([0xff, 0xd9]) else {
        throw Abort(.badRequest, reason: "Supply a base64 JPEG under 2 MB.")
    }
    return jpeg
}
