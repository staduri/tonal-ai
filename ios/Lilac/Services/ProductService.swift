import LilacCore
import UIKit
import Vision

/// Looks up products in Open Food Facts, a free public database. Only the barcode number or the searched words are sent.
struct ProductService: Sendable {
    static let shared = ProductService()

    private actor Pace {
        private var pace = RequestPace()
        func take() -> Bool { pace.take(at: .now) }
        func hold() { pace.hold(at: .now) }
    }
    private let pace = Pace()

    /// Nil when nobody has added the product yet.
    func lookup(_ barcode: String) async throws -> FoodDraft? {
        let (data, code) = try await HTTP.send(HTTP.request("GET", OpenFoodFacts.url(barcode), headers: ["User-Agent": "Lilac/1.0"], timeout: 15))
        switch code {
        case 200, 404: return OpenFoodFacts.parse(data, barcode: barcode)
        case 429, 503: throw ServiceError.rejected("Open Food Facts is busy. Try again in a minute, or photograph the label.")
        default: throw ServiceError.server("Open Food Facts", code)
        }
    }

    /// Products whose name or brand fits these words, best first. Empty when none do.
    func search(_ words: String) async throws -> [ProductMatch] {
        guard let body = OpenFoodFacts.searchBody(words) else { return [] }
        let busy = ServiceError.rejected("Open Food Facts is busy. Try again in a minute, or photograph the label.")
        guard await pace.take() else { throw busy }
        let (data, code) = try await HTTP.send(HTTP.request("POST", OpenFoodFacts.searchURL, headers: ["User-Agent": "Lilac/1.0"], json: body, timeout: 15))
        switch code {
        case 200: break
        case 429, 503:
            await pace.hold()
            throw busy
        default: throw ServiceError.server("Open Food Facts", code)
        }
        guard let found = OpenFoodFacts.parseMatches(data, for: words) else { throw ServiceError.unreadable("Open Food Facts") }
        return found
    }

    /// The first readable product barcode in a photo.
    func barcode(in photo: Data) async -> String? { await barcode { VNImageRequestHandler(data: photo) } }

    /// Reads the full-size photo, because a barcode on the edge of it is too small once shrunk for sending.
    func barcode(in photo: UIImage) async -> String? {
        guard let image = photo.cgImage else { return nil }
        return await barcode { VNImageRequestHandler(cgImage: image) }
    }

    private func barcode(_ photo: @escaping @Sendable () -> VNImageRequestHandler) async -> String? {
        await Task.detached {
            // The older reader is a second chance, and the only one that finds anything in the simulator.
            for revision in [VNDetectBarcodesRequest.currentRevision, VNDetectBarcodesRequestRevision2] {
                let request = VNDetectBarcodesRequest()
                request.revision = revision
                request.symbologies = [.ean13, .ean8, .upce]
                #if targetEnvironment(simulator)
                // The simulator has no Neural Engine, and every request fails without this.
                for (stage, devices) in (try? request.supportedComputeStageDevices) ?? [:] {
                    if let cpu = devices.first(where: { if case .cpu = $0 { true } else { false } }) { request.setComputeDevice(cpu, for: stage) }
                }
                #endif
                try? photo().perform([request])
                if let code = (request.results ?? []).lazy.compactMap({ $0.payloadStringValue.flatMap(Barcode.normalize) }).first { return code }
            }
            return nil
        }.value
    }

    /// Small enough to send, large enough to read. Redrawing also drops the photo's location and camera details.
    static func labelJPEG(_ image: UIImage) -> Data? {
        let long = max(image.size.width, image.size.height) * image.scale
        guard long > 0 else { return nil }
        let k = min(1, 1600 / long) * image.scale
        let size = CGSize(width: (image.size.width * k).rounded(), height: (image.size.height * k).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.8) { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
