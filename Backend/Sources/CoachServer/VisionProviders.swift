import Foundation

struct DeepSeekCoachingProvider: CoachingProvider {
    let name = "deepseek"
    var apiKey: String
    var model: String = "deepseek-flash"
    var http: VisionHTTP = .live

    func coach(jpeg: Data) async throws -> CoachingResponse {
        let text = try await complete(system: CoachingPrompt.system, user: CoachingPrompt.user, jpeg: jpeg, maxTokens: 400)
        return CoachingResponse(tips: try parseCoachingTips(from: text), isMock: false)
    }

    func frame(jpeg: Data) async throws -> FramingPlan {
        try parseFramingPlan(from: await complete(system: FramingPrompt.system, user: FramingPrompt.user, jpeg: jpeg, maxTokens: 400))
    }

    private func complete(system: String, user: String, jpeg: Data, maxTokens: Int) async throws -> String {
        struct Body: Encodable {
            struct Message: Encodable {
                struct Part: Encodable {
                    struct ImageURL: Encodable {
                        let url: String
                    }
                    var type: String
                    var text: String?
                    var image_url: ImageURL?

                    enum CodingKeys: String, CodingKey { case type, text, image_url }

                    func encode(to encoder: Encoder) throws {
                        var container = encoder.container(keyedBy: CodingKeys.self)
                        try container.encode(type, forKey: .type)
                        try container.encodeIfPresent(text, forKey: .text)
                        try container.encodeIfPresent(image_url, forKey: .image_url)
                    }
                }
                let role: String
                let content: [Part]
            }
            struct ResponseFormat: Encodable { let type: String }
            let model: String
            let messages: [Message]
            let response_format: ResponseFormat
            let max_tokens: Int
        }

        struct Reply: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable { let content: String? }
                let message: Message
            }
            let choices: [Choice]
        }

        let url = URL(string: "https://api.deepseek.com/chat/completions")!
        let body = Body(
            model: model,
            messages: [
                .init(role: "system", content: [
                    .init(type: "text", text: system, image_url: nil)
                ]),
                .init(role: "user", content: [
                    .init(type: "text", text: user, image_url: nil),
                    .init(
                        type: "image_url",
                        text: nil,
                        image_url: .init(url: "data:image/jpeg;base64,\(jpeg.base64EncodedString())")
                    )
                ])
            ],
            response_format: .init(type: "json_object"),
            max_tokens: maxTokens
        )
        let request = try jsonRequest(
            url: url,
            headers: ["Authorization": "Bearer \(apiKey)"],
            body: body
        )
        let (data, response) = try await http.data(for: request)
        try requireSuccess(response.statusCode)
        guard let content = try JSONDecoder().decode(Reply.self, from: data).choices.first?.message.content,
              !content.isEmpty else {
            throw CoachingProviderError.invalidOutput
        }
        return content
    }
}
