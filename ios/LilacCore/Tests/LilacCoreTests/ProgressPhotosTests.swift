import CryptoKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import LilacCore

private let monday = DayKey(year: 2026, month: 3, day: 2)
private let tuesday = DayKey(year: 2026, month: 3, day: 3)

@Suite struct ProgressPhotosTests {
    let folder = PhotoFolder(url: FileManager.default.temporaryDirectory.appending(path: "lilac-photos-\(UUID().uuidString)"))
    let key = SymmetricKey(size: .bits256)
    let m = UUID()
    let jpeg = Data("not really a picture".utf8)

    private func add(_ angle: PhotoAngle = .front, to measurement: UUID? = nil, now: Date = .now) throws -> PhotoFile {
        try folder.add(jpeg, measurement: measurement ?? m, angle: angle, day: monday, key: key, now: now)
    }

    @Test func nameRoundTrips() {
        let f = PhotoFile(measurement: m, angle: .side, day: monday, added: 12, state: .kept)
        #expect(PhotoFile(name: f.name) == f)
        #expect(PhotoFile(name: ".DS_Store") == nil)
        #expect(PhotoFile(name: "2026-03-02~x.kept") == nil)
        let newer = PhotoFile(measurement: m, angle: PhotoAngle(rawValue: "overhead"), day: monday, added: 12)
        #expect(PhotoFile(name: newer.name)?.angle.name == "Overhead")
    }

    @Test func savedPhotoIsEncryptedAndOpensOnlyWithItsKey() throws {
        let f = try add()
        #expect(folder.files() == [f])
        let raw = try Data(contentsOf: folder.url.appending(path: f.name))
        #expect(raw.range(of: jpeg) == nil)
        #expect(try folder.open(f, key: key) == jpeg)
        #expect(throws: (any Error).self) { try folder.open(f, key: SymmetricKey(size: .bits256)) }
        let excluded = try folder.url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        #expect(excluded == true)
    }

    @Test func oneFileCannotStandInForAnother() throws {
        let a = try add(.front), b = try add(.back)
        try FileManager.default.removeItem(at: folder.url.appending(path: b.name))
        try FileManager.default.copyItem(at: folder.url.appending(path: a.name), to: folder.url.appending(path: b.name))
        #expect(throws: (any Error).self) { try folder.open(b, key: key) }
    }

    @Test func crashBeforeTheRecordLeavesNothing() throws {
        _ = try add()
        folder.settle(known: [:])
        #expect(folder.files().isEmpty)
    }

    @Test func crashAfterTheRecordKeepsThePhoto() throws {
        _ = try add()
        folder.settle(known: [m: monday])
        #expect(folder.files().map(\.state) == [.kept])
        #expect(try folder.open(folder.files()[0], key: key) == jpeg)
    }

    @Test func halfWrittenFileGoes() throws {
        try FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: true)
        let f = PhotoFile(measurement: m, angle: .front, day: monday, added: 1, state: .partial)
        try Data([1]).write(to: folder.url.appending(path: f.name))
        folder.settle(known: nil)
        #expect(folder.files().isEmpty)
    }

    @Test func restoreAndUndoKeepEveryPhoto() throws {
        _ = try add()
        folder.settle(known: [m: monday])
        // The restored backup has never heard of this measurement, and the app is opened a few times.
        let other = UUID()
        for _ in 0..<3 { folder.settle(known: [other: tuesday]) }
        folder.settle(known: [:])
        #expect(folder.files().map(\.measurement) == [m])
        #expect(folder.files()[0].day == monday)
        // Undo brings the measurement back, and the photo is still on it.
        folder.settle(known: [m: monday])
        #expect(try folder.open(folder.files()[0], key: key) == jpeg)
    }

    @Test func unreadableDatabaseRemovesNoWholePhoto() throws {
        _ = try add(.front)
        folder.settle(known: [m: monday])
        _ = try add(.side)
        folder.settle(known: nil)
        folder.settle(known: [:])
        #expect(folder.files().count == 2)
    }

    @Test func deletingTheMeasurementDeletesItsPhotosOnly() throws {
        let other = UUID()
        _ = try add(.front); _ = try add(.back); _ = try add(.front, to: other)
        folder.settle(known: [m: monday, other: monday])
        folder.hold(measurement: m)
        folder.settle(known: [other: monday])
        #expect(folder.files().map(\.measurement) == [other])
    }

    @Test func failedDeletePutsPhotosBack() throws {
        _ = try add()
        folder.settle(known: [m: monday])
        folder.hold(measurement: m)
        #expect(folder.files().map(\.state) == [.pending])
        folder.settle(known: [m: monday])
        #expect(folder.files().map(\.state) == [.kept])
    }

    @Test func retakeReplacesEvenWhenTheClockWentBack() throws {
        _ = try add(now: Date(timeIntervalSince1970: 2_000_000_000))
        folder.settle(known: [m: monday])
        let new = try add(now: Date(timeIntervalSince1970: 1_000_000_000))
        folder.settle(known: [m: monday])
        #expect(folder.files().map(\.id) == [new.id])
    }

    @Test func dateFollowsTheMeasurement() throws {
        _ = try add()
        folder.settle(known: [m: tuesday])
        #expect(folder.files().map(\.day) == [tuesday])
    }

    @Test func locationAndCameraAreStrippedAndSizeIsBounded() throws {
        let context = try #require(CGContext(data: nil, width: 3000, height: 1500, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(context.makeImage())
        let made = NSMutableData()
        let target = try #require(CGImageDestinationCreateWithData(made, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(target, image, [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 10.5, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 20.5, kCGImagePropertyGPSLongitudeRef: "E"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:03:02 08:00:00"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Camera maker"],
        ] as CFDictionary)
        #expect(CGImageDestinationFinalize(target))
        func properties(_ d: Data) throws -> [CFString: Any] {
            let s = try #require(CGImageSourceCreateWithData(d as CFData, nil))
            return try #require(CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any])
        }
        #expect(try properties(made as Data)[kCGImagePropertyGPSDictionary] != nil)
        let clean = try #require(PhotoImage.clean(made as Data))
        let p = try properties(clean)
        #expect(p[kCGImagePropertyGPSDictionary] == nil)
        #expect((p[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal] == nil)
        #expect((p[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFMake] == nil)
        // Turned upright, then shrunk.
        #expect(p[kCGImagePropertyPixelWidth] as? Int == 1024)
        #expect(p[kCGImagePropertyPixelHeight] as? Int == 2048)
        #expect(PhotoImage.clean(Data("nope".utf8)) == nil)
    }

    @Test func backupsAndPlanFilesDoNotMentionPhotos() throws {
        _ = try add()
        let json = String(decoding: try PlanFile(measurements: [BodyMeasurement(id: m, day: monday)]).data(), as: UTF8.self)
        #expect(!json.lowercased().contains("photo"))
    }
}
