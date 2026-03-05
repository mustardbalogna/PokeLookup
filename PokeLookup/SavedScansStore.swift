import Foundation
import Photos
import UIKit
import Combine

struct SavedScan: Identifiable, Codable, Equatable {
    let id: UUID
    let createdAt: Date
    let imageFilename: String
    let name: String
    let setNumber: String
}

@MainActor
final class SavedScansStore: ObservableObject {
    @Published private(set) var scans: [SavedScan] = []

    private let fileManager = FileManager.default
    private let directoryURL: URL
    private let metadataURL: URL

    init() {
        let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first
        let baseURL = documents ?? URL(fileURLWithPath: NSTemporaryDirectory())
        directoryURL = baseURL.appendingPathComponent("SavedScans", isDirectory: true)
        metadataURL = directoryURL.appendingPathComponent("scans.json")
        createDirectoryIfNeeded()
        loadMetadata()
    }

    func addScan(image: UIImage, name: String, setNumber: String) -> SavedScan? {
        createDirectoryIfNeeded()
        let id = UUID()
        let filename = "\(id.uuidString).jpg"
        let fileURL = directoryURL.appendingPathComponent(filename)

        guard let data = image.jpegData(compressionQuality: 0.9) else { return nil }
        do {
            try data.write(to: fileURL, options: .atomic)
        } catch {
            return nil
        }

        let scan = SavedScan(
            id: id,
            createdAt: Date(),
            imageFilename: filename,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            setNumber: setNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        scans.insert(scan, at: 0)
        saveMetadata()
        return scan
    }

    func deleteScan(_ scan: SavedScan) {
        let fileURL = directoryURL.appendingPathComponent(scan.imageFilename)
        try? fileManager.removeItem(at: fileURL)
        scans.removeAll { $0.id == scan.id }
        saveMetadata()
    }

    func deleteScans(at offsets: IndexSet) {
        let targets = offsets.map { scans[$0] }
        for scan in targets {
            deleteScan(scan)
        }
    }

    func image(for scan: SavedScan) -> UIImage? {
        let fileURL = directoryURL.appendingPathComponent(scan.imageFilename)
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return UIImage(data: data)
    }

    func saveToPhotoLibrary(_ image: UIImage) async -> Bool {
        let status = await requestAddPhotoAuthorization()
        guard status == .authorized || status == .limited else {
            return false
        }

        return await withCheckedContinuation { continuation in
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }) { success, _ in
                continuation.resume(returning: success)
            }
        }
    }

    private func requestAddPhotoAuthorization() async -> PHAuthorizationStatus {
        await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
                continuation.resume(returning: status)
            }
        }
    }

    private func createDirectoryIfNeeded() {
        if !fileManager.fileExists(atPath: directoryURL.path) {
            try? fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        }
    }

    private func loadMetadata() {
        guard let data = try? Data(contentsOf: metadataURL) else { return }
        do {
            scans = try JSONDecoder().decode([SavedScan].self, from: data)
        } catch {
            scans = []
        }
    }

    private func saveMetadata() {
        do {
            let data = try JSONEncoder().encode(scans)
            try data.write(to: metadataURL, options: .atomic)
        } catch {
            // Keep existing metadata if save fails.
        }
    }
}
