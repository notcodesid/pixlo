import XCTest
@testable import CoachServer

final class ProviderTests: XCTestCase {
    private let jpeg = Data([0xff, 0xd8, 0xff, 0xd9])
    private let tipsJSON = """
    {"tips":[\
    {"category":"Framing","instruction":"Step back until both feet fit in the frame."},\
    {"category":"Light","instruction":"Turn until the window light hits the subject's face."},\
    {"category":"Background","instruction":"Take one step left until the bin is out of the edge."}\
    ]}
    """

    func testParsesFencedJSON() throws {
        let tips = try parseCoachingTips(from: "```json\n\(tipsJSON)\n```")
        XCTAssertEqual(tips.count, 3)
        XCTAssertEqual(tips[0].category, "Framing")
    }

    func testMakeProviderRequiresKeys() {
        XCTAssertThrowsError(try makeCoachingProvider(environment: ["COACH_PROVIDER": "deepseek"]))
        XCTAssertThrowsError(try makeCoachingProvider(environment: ["COACH_PROVIDER": "gemini"]))
        XCTAssertThrowsError(try makeCoachingProvider(environment: ["COACH_PROVIDER": "unknown"]))
        XCTAssertEqual(try makeCoachingProvider(environment: [:]).name, "mock")
    }

    func testDeepSeekParsesChatCompletion() async throws {
        let reply = """
        {"choices":[{"message":{"content":\(jsonString(tipsJSON))}}]}
        """
        let provider = DeepSeekCoachingProvider(apiKey: "test", http: stub(status: 200, body: reply))
        let result = try await provider.coach(jpeg: jpeg)
        XCTAssertEqual(result.tips.count, 3)
        XCTAssertFalse(result.isMock)
        XCTAssertEqual(result.tips[1].category, "Light")
    }

    func testGeminiParsesGenerateContent() async throws {
        let reply = """
        {"candidates":[{"content":{"parts":[{"text":\(jsonString(tipsJSON))}]}}]}
        """
        let provider = GeminiCoachingProvider(apiKey: "test", http: stub(status: 200, body: reply))
        let result = try await provider.coach(jpeg: jpeg)
        XCTAssertEqual(result.tips.count, 3)
        XCTAssertFalse(result.isMock)
        XCTAssertEqual(result.tips[2].category, "Background")
    }

    func testProviderHTTPErrorIsUnavailable() async {
        let provider = DeepSeekCoachingProvider(apiKey: "test", http: stub(status: 500, body: "{}"))
        do {
            _ = try await provider.coach(jpeg: jpeg)
            XCTFail("expected error")
        } catch let error as CoachingProviderError {
            XCTAssertEqual(error, .unavailable)
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testParsesFramingPlanFromThousandScaleBoxes() throws {
        let plan = try parseFramingPlan(from: """
        ```json
        {"subject":"laptop","subject_box":[400,300,650,700],"target_box":[350,150,600,550]}
        ```
        """)
        XCTAssertEqual(plan.subject, "laptop")
        XCTAssertEqual(plan.subjectBox?.x ?? 0, 0.3, accuracy: 1e-9)
        XCTAssertEqual(plan.subjectBox?.y ?? 0, 0.4, accuracy: 1e-9)
        XCTAssertEqual(plan.subjectBox?.width ?? 0, 0.4, accuracy: 1e-9)
        XCTAssertEqual(plan.subjectBox?.height ?? 0, 0.25, accuracy: 1e-9)
        XCTAssertEqual(plan.target?.x ?? 0, 0.15, accuracy: 1e-9)
        XCTAssertTrue(plan.isValid)
        XCTAssertFalse(plan.isMock)
    }

    func testParsesFramingPlanWithoutSubject() throws {
        let plan = try parseFramingPlan(from: #"{"subject":null}"#)
        XCTAssertNil(plan.subject)
        XCTAssertNil(plan.target)
        XCTAssertTrue(plan.isValid)
    }

    func testRejectsFramingPlanWithInvertedBox() {
        XCTAssertThrowsError(try parseFramingPlan(from: #"{"subject":"mug","subject_box":[600,300,400,500],"target_box":[300,300,500,500]}"#))
    }

    func testGeminiParsesFramePlan() async throws {
        let plan = #"{"subject":"person","subject_box":[300,400,900,600],"target_box":[250,150,850,350]}"#
        let reply = """
        {"candidates":[{"content":{"parts":[{"text":\(jsonString(plan))}]}}]}
        """
        let provider = GeminiCoachingProvider(apiKey: "test", http: stub(status: 200, body: reply))
        let result = try await provider.frame(jpeg: jpeg)
        XCTAssertEqual(result.subject, "person")
        XCTAssertEqual(result.target?.x ?? 0, 0.15, accuracy: 1e-9)
        XCTAssertTrue(result.isValid)
    }

    func testDeepSeekParsesFramePlan() async throws {
        let plan = #"{"subject":"mug","subject_box":[500,450,700,600],"target_box":[400,300,700,520]}"#
        let reply = """
        {"choices":[{"message":{"content":\(jsonString(plan))}}]}
        """
        let provider = DeepSeekCoachingProvider(apiKey: "test", http: stub(status: 200, body: reply))
        let result = try await provider.frame(jpeg: jpeg)
        XCTAssertEqual(result.subject, "mug")
        XCTAssertTrue(result.isValid)
    }

    private func stub(status: Int, body: String) -> VisionHTTP {
        VisionHTTP { _ in
            let response = HTTPURLResponse(
                url: URL(string: "https://example.com")!,
                statusCode: status,
                httpVersion: nil,
                headerFields: nil
            )!
            return (Data(body.utf8), response)
        }
    }

    private func jsonString(_ value: String) -> String {
        String(data: try! JSONEncoder().encode(value), encoding: .utf8)!
    }
}
