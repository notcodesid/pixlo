import XCTVapor
@testable import CoachServer

final class RoutesTests: XCTestCase {
    func testHealth() throws {
        let app = Application(.testing)
        defer { app.shutdown() }
        try configure(app, provider: MockCoachingProvider())
        try app.test(.GET, "health") { response in
            XCTAssertEqual(response.status, .ok)
            struct Health: Content { let status: String; let provider: String }
            let health = try response.content.decode(Health.self)
            XCTAssertEqual(health.provider, "mock")
        }
    }

    func testRejectsInvalidImage() throws {
        let app = Application(.testing)
        defer { app.shutdown() }
        try configure(app, provider: MockCoachingProvider())
        try app.test(.POST, "v1/coach", beforeRequest: { request in
            try request.content.encode(CoachingRequest(imageBase64: "not-an-image"))
        }, afterResponse: { response in
            XCTAssertEqual(response.status, .badRequest)
        })
    }

    func testReturnsThreeExplicitlyMockTips() throws {
        let app = Application(.testing)
        defer { app.shutdown() }
        try configure(app, provider: MockCoachingProvider())
        // Minimal JPEG envelope exercises the transport contract, not image decoding.
        let image = Data([0xff, 0xd8, 0xff, 0xd9]).base64EncodedString()
        try app.test(.POST, "v1/coach", beforeRequest: { request in
            try request.content.encode(CoachingRequest(imageBase64: image))
        }, afterResponse: { response in
            XCTAssertEqual(response.status, .ok)
            let result = try response.content.decode(CoachingResponse.self)
            XCTAssertEqual(result.tips.count, 3)
            XCTAssertTrue(result.isMock)
        })
    }

    func testRejectsMalformedProviderResponse() throws {
        struct InvalidProvider: CoachingProvider {
            func coach(jpeg: Data) async throws -> CoachingResponse {
                CoachingResponse(tips: [], isMock: false)
            }
        }
        let app = Application(.testing)
        defer { app.shutdown() }
        try configure(app, provider: InvalidProvider())
        try app.test(.POST, "v1/coach", beforeRequest: { request in
            try request.content.encode(CoachingRequest(imageBase64: Data([0xff, 0xd8, 0xff, 0xd9]).base64EncodedString()))
        }, afterResponse: { response in
            XCTAssertEqual(response.status, .badGateway)
        })
    }

    func testUnavailableProviderIsBadGateway() throws {
        struct FailingProvider: CoachingProvider {
            func coach(jpeg: Data) async throws -> CoachingResponse {
                throw CoachingProviderError.unavailable
            }
        }
        let app = Application(.testing)
        defer { app.shutdown() }
        try configure(app, provider: FailingProvider())
        try app.test(.POST, "v1/coach", beforeRequest: { request in
            try request.content.encode(CoachingRequest(imageBase64: Data([0xff, 0xd8, 0xff, 0xd9]).base64EncodedString()))
        }, afterResponse: { response in
            XCTAssertEqual(response.status, .badGateway)
        })
    }

    func testFrameReturnsExplicitlyMockPlan() throws {
        let app = Application(.testing)
        defer { app.shutdown() }
        try configure(app, provider: MockCoachingProvider())
        try app.test(.POST, "v1/frame", beforeRequest: { request in
            try request.content.encode(CoachingRequest(imageBase64: Data([0xff, 0xd8, 0xff, 0xd9]).base64EncodedString()))
        }, afterResponse: { response in
            XCTAssertEqual(response.status, .ok)
            let plan = try response.content.decode(FramingPlan.self)
            XCTAssertTrue(plan.isMock)
            XCTAssertTrue(plan.isValid)
            XCTAssertNotNil(plan.target)
        })
    }

    func testFrameRejectsInvalidImage() throws {
        let app = Application(.testing)
        defer { app.shutdown() }
        try configure(app, provider: MockCoachingProvider())
        try app.test(.POST, "v1/frame", beforeRequest: { request in
            try request.content.encode(CoachingRequest(imageBase64: "not-an-image"))
        }, afterResponse: { response in
            XCTAssertEqual(response.status, .badRequest)
        })
    }

    func testFrameRejectsOutOfFramePlan() throws {
        struct OutOfFrameProvider: CoachingProvider {
            func coach(jpeg: Data) async throws -> CoachingResponse { CoachingResponse(tips: [], isMock: false) }
            func frame(jpeg: Data) async throws -> FramingPlan {
                FramingPlan(subject: "mug", subjectBox: .init(x: 0.8, y: 0.2, width: 0.4, height: 0.2),
                            target: .init(x: 0.3, y: 0.3, width: 0.4, height: 0.2), isMock: false)
            }
        }
        let app = Application(.testing)
        defer { app.shutdown() }
        try configure(app, provider: OutOfFrameProvider())
        try app.test(.POST, "v1/frame", beforeRequest: { request in
            try request.content.encode(CoachingRequest(imageBase64: Data([0xff, 0xd8, 0xff, 0xd9]).base64EncodedString()))
        }, afterResponse: { response in
            XCTAssertEqual(response.status, .badGateway)
        })
    }

    func testFrameWithoutProviderSupportIsBadGateway() throws {
        struct CoachOnlyProvider: CoachingProvider {
            func coach(jpeg: Data) async throws -> CoachingResponse { CoachingResponse(tips: [], isMock: false) }
        }
        let app = Application(.testing)
        defer { app.shutdown() }
        try configure(app, provider: CoachOnlyProvider())
        try app.test(.POST, "v1/frame", beforeRequest: { request in
            try request.content.encode(CoachingRequest(imageBase64: Data([0xff, 0xd8, 0xff, 0xd9]).base64EncodedString()))
        }, afterResponse: { response in
            XCTAssertEqual(response.status, .badGateway)
        })
    }
}
