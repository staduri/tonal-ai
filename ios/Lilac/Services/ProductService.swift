import LilacCore
import UIKit
import Vision

/// Looks up a scanned product in Open Food Facts, a free public database. Only the barcode number is sent.
struct ProductService: Sendable {
    static let shared = ProductService()

    /// Nil when nobody has added the product yet.
    func lookup(_ barcode: String) async throws -> FoodDraft? {
        let (data, code) = try await HTTP.send(HTTP.request("GET", OpenFoodFacts.url(barcode), headers: ["User-Agent": "Lilac/1.0"], timeout: 15))
        switch code {
        case 200, 404: return OpenFoodFacts.parse(data, barcode: barcode)
        case 429, 503: throw ServiceError.rejected("Open Food Facts is busy. Try again in a minute, or photograph the label.")
        default: throw ServiceError.server("Open Food Facts", code)
        }
    }

    /// The first readable product barcode in a photo.
    func barcode(in photo: Data) async -> String? {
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
                try? VNImageRequestHandler(data: photo).perform([request])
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
