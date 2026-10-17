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

struct GeminiCoachingProvider: CoachingProvider {
    let name = "gemini"
    var apiKey: String
    var model: String = "gemini-3.5-flash-lite"
    var http: VisionHTTP = .live

    private static let tipsSchema = GeminiRequest.GenerationConfig.Schema(
        type: "OBJECT",
        properties: [
            "tips": .init(
                type: "ARRAY",
                items: .init(
                    type: "OBJECT",
                    properties: [
                        "category": .init(type: "STRING"),
                        "instruction": .init(type: "STRING")
                    ],
                    required: ["category", "instruction"]
                )
            )
        ],
        required: ["tips"]
    )

    func coach(jpeg: Data) async throws -> CoachingResponse {
        let text = try await complete(system: CoachingPrompt.system, user: CoachingPrompt.user, jpeg: jpeg,
                                      temperature: 0.4, maxTokens: 400, schema: Self.tipsSchema)
        return CoachingResponse(tips: try parseCoachingTips(from: text), isMock: false)
    }

    // Boxes come back in Gemini's native [ymin, xmin, ymax, xmax] form, so a JSON response is enough here.
    // Framing needs the layout, not fine detail, so the image is read at low resolution (about 280 tokens),
    // which answers faster while the phone waits.
    func frame(jpeg: Data) async throws -> FramingPlan {
        try parseFramingPlan(from: await complete(system: FramingPrompt.system, user: FramingPrompt.user, jpeg: jpeg,
                                                  temperature: 0.2, maxTokens: 400, schema: nil,
                                                  mediaResolution: "MEDIA_RESOLUTION_LOW"))
    }

    private func complete(system: String, user: String, jpeg: Data, temperature: Double, maxTokens: Int,
                          schema: GeminiRequest.GenerationConfig.Schema?, mediaResolution: String? = nil) async throws -> String {
        struct Reply: Decodable {
            struct Candidate: Decodable {
                struct Content: Decodable {
                    struct Part: Decodable { let text: String? }
                    let parts: [Part]?
                }
                let content: Content?
            }
            let candidates: [Candidate]?
        }

        let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent")!
        let body = GeminiRequest(
            systemInstruction: .init(parts: [.init(text: system)]),
            contents: [
                .init(parts: [
                    .init(inline_data: .init(mime_type: "image/jpeg", data: jpeg.base64EncodedString())),
                    .init(text: user)
                ])
            ],
            generationConfig: .init(
                temperature: temperature,
                maxOutputTokens: maxTokens,
                responseMimeType: "application/json",
                responseSchema: schema,
                mediaResolution: mediaResolution
            )
        )
        let request = try jsonRequest(url: url, headers: ["x-goog-api-key": apiKey], body: body)
        let (data, response) = try await http.data(for: request)
        try requireSuccess(response.statusCode)
        guard let text = try JSONDecoder().decode(Reply.self, from: data)
            .candidates?.first?.content?.parts?
            .compactMap(\.text).first,
              !text.isEmpty else {
            throw CoachingProviderError.invalidOutput
        }
        return text
    }
}

struct GeminiRequest: Encodable {
    struct SystemInstruction: Encodable {
        struct Part: Encodable { let text: String }
        let parts: [Part]
    }
    struct Content: Encodable {
        struct Part: Encodable {
            struct InlineData: Encodable {
                let mime_type: String
                let data: String
            }
            var text: String? = nil
            var inline_data: InlineData? = nil

            enum CodingKeys: String, CodingKey { case text, inline_data }

            func encode(to encoder: Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encodeIfPresent(text, forKey: .text)
                try container.encodeIfPresent(inline_data, forKey: .inline_data)
            }
        }
        let parts: [Part]
    }
    struct GenerationConfig: Encodable {
        struct Schema: Encodable {
            struct Property: Encodable {
                struct Items: Encodable {
                    struct TipProperty: Encodable { let type: String }
                    let type: String
                    let properties: [String: TipProperty]
                    let required: [String]
                }
                let type: String
                var items: Items?
            }
            let type: String
            let properties: [String: Property]
            let required: [String]
        }
        let temperature: Double
        let maxOutputTokens: Int
        let responseMimeType: String
        let responseSchema: Schema?
        var mediaResolution: String? = nil
    }
    let systemInstruction: SystemInstruction
    let contents: [Content]
    let generationConfig: GenerationConfig
}

struct ConfigurationError: Error, CustomStringConvertible {
    let description: String
}

func makeCoachingProvider(
    environment: [String: String] = ProcessInfo.processInfo.environment,
    http: VisionHTTP = .live
) throws -> any CoachingProvider {
    let selected = (environment["COACH_PROVIDER"] ?? "mock")
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .lowercased()
    switch selected {
    case "", "mock":
        return MockCoachingProvider()
    case "deepseek":
        guard let key = environment["DEEPSEEK_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty else {
            throw ConfigurationError(description: "DEEPSEEK_API_KEY is required when COACH_PROVIDER=deepseek.")
        }
        let model = environment["DEEPSEEK_MODEL"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return DeepSeekCoachingProvider(
            apiKey: key,
            model: (model?.isEmpty == false ? model! : "deepseek-flash"),
            http: http
        )
    case "gemini":
        guard let key = environment["GEMINI_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty else {
            throw ConfigurationError(description: "GEMINI_API_KEY is required when COACH_PROVIDER=gemini.")
        }
        let model = environment["GEMINI_MODEL"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return GeminiCoachingProvider(
            apiKey: key,
            model: (model?.isEmpty == false ? model! : "gemini-3.5-flash-lite"),
            http: http
        )
    default:
        throw ConfigurationError(description: "Unknown COACH_PROVIDER '\(selected)'. Use mock, deepseek, or gemini.")
    }
}
