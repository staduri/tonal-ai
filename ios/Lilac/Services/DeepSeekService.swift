import Foundation
import LilacCore

struct DeepSeekService: Sendable {
    static let shared = DeepSeekService()
    private let url = URL(string: "https://api.deepseek.com/chat/completions")!

    var isConnected: Bool { Keychain.get(.deepSeekKey) != nil }

    func save(key: String) async throws {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let (_, code) = try await HTTP.send(HTTP.request("GET", URL(string: "https://api.deepseek.com/models")!, headers: ["Authorization": "Bearer \(key)"]))
        guard code == 200 else { throw code == 401 ? ServiceError.rejected("DeepSeek didn't accept that key.") : ServiceError.server("DeepSeek", code) }
        guard Keychain.set(.deepSeekKey, key) else { throw ServiceError.rejected("Couldn't save the key to this iPhone's keychain.") }
    }

    func disconnect() { Keychain.set(.deepSeekKey, nil) }

    /// Asks once and, when the reply fails `parse`, once more. JSON mode can return a blank answer.
    func ask<T>(_ prompt: AI.Prompt, photos: [Data] = [], parse: (String) throws -> T) async throws -> T {
        for _ in 0..<2 {
            let text = try await reply(to: prompt, photos: photos)
            if let value = try? parse(text) { return value }
        }
        throw ServiceError.unreadable("DeepSeek")
    }

    private func reply(to prompt: AI.Prompt, photos: [Data]) async throws -> String {
        guard let key = Keychain.get(.deepSeekKey) else { throw ServiceError.rejected("Add a DeepSeek key in Settings to use this.") }
        struct Body: Encodable {
            struct Part: Encodable {
                struct Image: Encodable { var url: String; var detail = "high" }
                var type: String
                var text: String?
                var image_url: Image?
            }
            enum Content: Encodable {
                case text(String), parts([Part])
                func encode(to encoder: Encoder) throws {
                    var c = encoder.singleValueContainer()
                    switch self {
                    case .text(let t): try c.encode(t)
                    case .parts(let p): try c.encode(p)
                    }
                }
            }
            struct Message: Encodable { var role: String; var content: Content }
            struct Mode: Encodable { var type: String }
            var model = "deepseek-flash"
            var messages: [Message]
            var response_format = Mode(type: "json_object")
            var thinking = Mode(type: "disabled")
            var max_tokens: Int
        }
        struct Reply: Decodable {
            struct Choice: Decodable { struct Message: Decodable { var content: String? }; var message: Message }
            var choices: [Choice]
        }
        let images = photos.map { Body.Part(type: "image_url", image_url: .init(url: "data:image/jpeg;base64," + $0.base64EncodedString())) }
        let user: Body.Content = images.isEmpty ? .text(prompt.user) : .parts([.init(type: "text", text: prompt.user)] + images)
        let body = Body(messages: [.init(role: "system", content: .text(prompt.system)), .init(role: "user", content: user)], max_tokens: prompt.maxTokens)
        let (data, code) = try await HTTP.send(HTTP.request("POST", url, headers: ["Authorization": "Bearer \(key)"], json: try JSONEncoder().encode(body), timeout: photos.isEmpty ? 60 : 120))
        switch code {
        case 200: break
        case 401: throw ServiceError.signedOut("DeepSeek")
        case 402: throw ServiceError.rejected("Your DeepSeek balance has run out.")
        default: throw ServiceError.server("DeepSeek", code)
        }
        return (try? JSONDecoder().decode(Reply.self, from: data))?.choices.first?.message.content ?? ""
    }
}
