@preconcurrency import AVFoundation
import SwiftUI
import UIKit
@preconcurrency import Vision
import Combine

struct SnapshotScannerView: View {
    enum Phase {
        case camera
        case selecting
        case confirming
    }

    enum ScanLanguage: String, CaseIterable, Identifiable {
        case english
        case japanese

        var id: String { rawValue }
        var label: String {
            switch self {
            case .english:
                return "English"
            case .japanese:
                return "Japanese"
            }
        }
    }

    static var isAvailable: Bool {
        AVCaptureDevice.default(for: .video) != nil
    }

    let onScan: (String, String, UIImage?, Bool, Bool, Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel = SnapshotScannerViewModel()
    @State private var phase: Phase = .camera
    @State private var recognizedLines: [String] = []
    @State private var nameCandidates: [String] = []
    @State private var setCandidates: [String] = []
    @State private var selectedName = ""
    @State private var selectedSet = ""
    @State private var isValidatingNames = false
    @State private var scanLanguage: ScanLanguage = .english
    @State private var didSetLanguageManually = false
    @State private var isBuildingJapaneseIndex = false
    @State private var englishNameForSearch = ""
    @State private var capturedImage: UIImage?
    @State private var saveInApp = true
    @State private var saveToPhotos = false

    var body: some View {
        Group {
            switch phase {
            case .camera:
                cameraView
            case .selecting:
                selectionView
            case .confirming:
                confirmView
            }
        }
        .onAppear {
            viewModel.onRecognized = { lines in
                capturedImage = viewModel.lastCapturedImage
                recognizedLines = lines
                if !didSetLanguageManually, containsJapaneseCharacters(in: lines.joined(separator: " ")) {
                    scanLanguage = .japanese
                }
                let rawNameCandidates = isJapanese
                    ? extractJapaneseTokens(from: lines)
                    : extractNameCandidates(from: lines)
                nameCandidates = rawNameCandidates
                setCandidates = extractSetCandidates(from: lines)
                selectedName = rawNameCandidates.first ?? ""
                selectedSet = setCandidates.first ?? ""
                englishNameForSearch = ""
                phase = .selecting

                if isJapanese {
                    isBuildingJapaneseIndex = true
                    Task {
                        await PokemonNameIndex.shared.ensureIndex()
                        let matches = await PokemonNameIndex.shared.filterJapaneseCandidates(rawNameCandidates)
                        if !matches.isEmpty {
                            nameCandidates = matches
                            if selectedName.isEmpty || !matches.contains(selectedName) {
                                selectedName = matches.first ?? ""
                            }
                        }
                        englishNameForSearch = await PokemonNameIndex.shared.englishName(forJapanese: selectedName) ?? ""
                        isBuildingJapaneseIndex = false
                    }
                } else {
                    guard !rawNameCandidates.isEmpty else { return }
                    isValidatingNames = true
                    Task {
                        let validated = await validatePokemonNames(rawNameCandidates)
                        if !validated.isEmpty {
                            nameCandidates = validated
                            if selectedName.isEmpty || !validated.contains(selectedName) {
                                selectedName = validated.first ?? ""
                            }
                        }
                        isValidatingNames = false
                    }
                }
            }
            viewModel.updateRecognitionLanguages(preferredLanguages)
            viewModel.start()
        }
        .onDisappear {
            viewModel.stop()
        }
        .onChange(of: phase) { newValue in
            if newValue == .camera {
                viewModel.start()
            } else {
                viewModel.stop()
            }
        }
        .onChange(of: selectedName) { newValue in
            guard isJapanese else { return }
            Task {
                englishNameForSearch = await PokemonNameIndex.shared.englishName(forJapanese: newValue) ?? ""
            }
        }
        .onChange(of: scanLanguage) { _ in
            didSetLanguageManually = true
            viewModel.updateRecognitionLanguages(preferredLanguages)
            guard isJapanese else {
                englishNameForSearch = ""
                return
            }
            isBuildingJapaneseIndex = true
            Task {
                await PokemonNameIndex.shared.ensureIndex()
                let matches = await PokemonNameIndex.shared.filterJapaneseCandidates(nameCandidates.isEmpty ? recognizedLines : nameCandidates)
                if !matches.isEmpty {
                    nameCandidates = matches
                    if selectedName.isEmpty || !matches.contains(selectedName) {
                        selectedName = matches.first ?? ""
                    }
                }
                englishNameForSearch = await PokemonNameIndex.shared.englishName(forJapanese: selectedName) ?? ""
                isBuildingJapaneseIndex = false
            }
        }
    }

    private var isJapanese: Bool {
        scanLanguage == .japanese
    }

    private var preferredLanguages: [String] {
        switch scanLanguage {
        case .english:
            return ["en-US"]
        case .japanese:
            return ["ja-JP"]
        }
    }

    private var cameraView: some View {
        ZStack {
            CameraPreview(session: viewModel.session)
                .ignoresSafeArea()

            VStack(spacing: 16) {
                HStack(spacing: 12) {
                    Button("Cancel") { dismiss() }
                        .padding(12)
                        .background(.thinMaterial)
                        .clipShape(Capsule())
                    Spacer()
                    VStack(alignment: .trailing, spacing: 6) {
                        Text("Language")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Picker("Language", selection: $scanLanguage) {
                            ForEach(ScanLanguage.allCases) { language in
                                Text(language.label).tag(language)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                    .padding(10)
                    .background(.thinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .padding([.top, .horizontal])

                Spacer()

                if let message = viewModel.errorMessage {
                    Text(message)
                        .foregroundStyle(.white)
                        .padding(12)
                        .background(.black.opacity(0.7))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                } else {
                    Text("Center the card, then tap Capture")
                        .foregroundStyle(.white)
                        .padding(12)
                        .background(.black.opacity(0.7))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                Button {
                    viewModel.capturePhoto()
                } label: {
                    ZStack {
                        Circle()
                            .fill(Color.white.opacity(0.25))
                            .frame(width: 72, height: 72)
                        Circle()
                            .stroke(Color.white, lineWidth: 4)
                            .frame(width: 64, height: 64)
                    }
                }
                .padding(.bottom, 32)
                .disabled(viewModel.isProcessing)
            }
        }
    }

    private var selectionView: some View {
        NavigationStack {
            List {
                Section("Pick the card name") {
                    Button("None") { selectedName = "" }
                    if isJapanese {
                        if isBuildingJapaneseIndex {
                            Text("Building Japanese name database…")
                                .foregroundStyle(.secondary)
                        } else if nameCandidates.isEmpty {
                            Text("No Japanese matches yet. Choose from all text below.")
                                .foregroundStyle(.secondary)
                        }
                    } else if isValidatingNames {
                        Text("Validating Pokémon names…")
                            .foregroundStyle(.secondary)
                    } else if nameCandidates.isEmpty {
                        Text("No name candidates found. Choose from all text below.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array((nameCandidates.isEmpty ? recognizedLines : nameCandidates).enumerated()), id: \.offset) { _, line in
                        Button {
                            selectedName = line
                        } label: {
                            HStack {
                                Text(line)
                                Spacer()
                                if selectedName == line {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }

                Section("Pick the set number") {
                    Button("None") { selectedSet = "" }
                    if setCandidates.isEmpty {
                        Text("No set candidates found. Choose from all text below.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array((setCandidates.isEmpty ? recognizedLines : setCandidates).enumerated()), id: \.offset) { _, line in
                        Button {
                            selectedSet = line
                        } label: {
                            HStack {
                                Text(line)
                                Spacer()
                                if selectedSet == line {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Select Text")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back") { phase = .camera }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Continue") {
                        phase = .confirming
                    }
                    .disabled(selectedName.isEmpty && selectedSet.isEmpty)
                }
            }
        }
    }

    private var confirmView: some View {
        NavigationStack {
            Form {
                Section("Confirm details") {
                    TextField("Name", text: $selectedName)
                    TextField("Set", text: $selectedSet)
                    Picker("Language", selection: $scanLanguage) {
                        ForEach(ScanLanguage.allCases) { language in
                            Text(language.label).tag(language)
                        }
                    }
                    .pickerStyle(.segmented)
                    if isJapanese, !englishNameForSearch.isEmpty {
                        Text("Search name: \(englishNameForSearch)")
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Save") {
                    Toggle("Save in app", isOn: $saveInApp)
                    Toggle("Save to Photos", isOn: $saveToPhotos)
                }
            }
            .navigationTitle("Confirm Search")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back") { phase = .selecting }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Search eBay") {
                        let searchName = englishNameForSearch.isEmpty ? selectedName : englishNameForSearch
                        onScan(searchName, selectedSet, capturedImage, saveInApp, saveToPhotos, isJapanese)
                        dismiss()
                    }
                    .disabled(selectedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                              selectedSet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func suggestedName(from lines: [String]) -> String {
        extractNameCandidates(from: lines).first ?? ""
    }

    private func suggestedSet(from lines: [String]) -> String {
        extractSetCandidates(from: lines).first ?? ""
    }

    private func extractNameCandidates(from lines: [String]) -> [String] {
        var candidates: [String] = []

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 3 else { continue }
            let letters = trimmed.filter { $0.isLetter }.count
            let digits = trimmed.filter { $0.isNumber }.count
            if letters >= 3 && digits <= 1 {
                candidates.append(trimmed)
            }
        }

        for word in lines.flatMap({ $0.split(whereSeparator: { !$0.isLetter }) }) {
            let candidate = String(word)
            guard candidate.count >= 3, candidate.count <= 15 else { continue }
            candidates.append(candidate)
        }

        return dedupePreserveOrder(candidates)
    }

    private func extractJapaneseTokens(from lines: [String]) -> [String] {
        var candidates: [String] = []
        for line in lines {
            let tokens = line
                .split(whereSeparator: { !containsJapaneseCharacter($0) })
                .map { String($0) }
                .filter { $0.count >= 2 }
            candidates.append(contentsOf: tokens)
        }
        return dedupePreserveOrder(candidates)
    }

    private func containsJapaneseCharacter(_ character: Character) -> Bool {
        for scalar in character.unicodeScalars {
            if isJapaneseScalar(scalar) {
                return true
            }
        }
        return false
    }

    private func isJapaneseScalar(_ scalar: Unicode.Scalar) -> Bool {
        let value = scalar.value
        return (0x3040...0x309F).contains(value) ||
            (0x30A0...0x30FF).contains(value) ||
            (0x4E00...0x9FFF).contains(value) ||
            (0xFF65...0xFF9F).contains(value)
    }

    private func validatePokemonNames(_ candidates: [String]) async -> [String] {
        let maxCandidates = 12
        let normalized = candidates
            .map { normalizePokemonNameCandidate($0) }
            .filter { !$0.isEmpty }

        var uniqueNormalized: [String] = []
        var seen = Set<String>()
        for name in normalized {
            if !seen.contains(name) {
                seen.insert(name)
                uniqueNormalized.append(name)
            }
            if uniqueNormalized.count >= maxCandidates { break }
        }

        guard !uniqueNormalized.isEmpty else { return [] }

        var validated = Set<String>()
        await withTaskGroup(of: String?.self) { group in
            for name in uniqueNormalized {
                group.addTask {
                    await fetchPokemonName(name)
                }
            }

            for await result in group {
                if let value = result {
                    validated.insert(value)
                }
            }
        }

        guard !validated.isEmpty else { return [] }
        return candidates.filter { validated.contains(normalizePokemonNameCandidate($0)) }
    }

    private func containsJapaneseCharacters(in text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let value = scalar.value
            if (0x3040...0x309F).contains(value) ||
                (0x30A0...0x30FF).contains(value) ||
                (0x4E00...0x9FFF).contains(value) ||
                (0xFF65...0xFF9F).contains(value) {
                return true
            }
        }
        return false
    }

    private func fetchPokemonName(_ normalizedName: String) async -> String? {
        guard let url = URL(string: "https://pokeapi.co/api/v2/pokemon/\(normalizedName)") else {
            return nil
        }

        do {
            let (_, response) = try await URLSession.shared.data(from: url)
            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode) else {
                return nil
            }
            return normalizedName
        } catch {
            return nil
        }
    }

    private func normalizePokemonNameCandidate(_ text: String) -> String {
        let lowered = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let replacedSpaces = lowered.replacingOccurrences(of: " ", with: "-")
        let allowed = Set("abcdefghijklmnopqrstuvwxyz-")
        let filtered = replacedSpaces.filter { allowed.contains($0) }
        return filtered.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    private func extractSetCandidates(from lines: [String]) -> [String] {
        let patterns = [
            "\\b[a-zA-Z]{2,6}\\d{1,3}[a-zA-Z]?\\s*\\d{1,3}\\s*/\\s*\\d{1,3}\\b",
            "\\b\\d{1,3}\\s*/\\s*\\d{1,3}\\b"
        ]

        var results: [String] = []
        for line in lines {
            for pattern in patterns {
                guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
                let range = NSRange(line.startIndex..., in: line)
                if let match = regex.firstMatch(in: line, range: range),
                   let matchRange = Range(match.range, in: line) {
                    results.append(String(line[matchRange]))
                }
            }
        }

        return dedupePreserveOrder(results)
    }

    private func dedupePreserveOrder(_ items: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for item in items {
            let key = item.lowercased()
            if !seen.contains(key) {
                seen.insert(key)
                result.append(item)
            }
        }
        return result
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> UIView {
        let view = PreviewView()
        view.videoPreviewLayer.session = session
        view.videoPreviewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}

final class PreviewView: UIView {
    override class var layerClass: AnyClass {
        AVCaptureVideoPreviewLayer.self
    }

    var videoPreviewLayer: AVCaptureVideoPreviewLayer {
        layer as? AVCaptureVideoPreviewLayer ?? AVCaptureVideoPreviewLayer()
    }
}

final class SnapshotScannerViewModel: NSObject, ObservableObject {
    @Published var errorMessage: String?
    @Published var isProcessing = false

    let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private let sessionQueue = DispatchQueue(label: "pokelookup.camera.session")
    private var isConfigured = false
    private var captureDelegate: SnapshotCaptureDelegate?
    private var recognitionLanguages: [String] = ["en-US", "ja-JP"]

    var onRecognized: (([String]) -> Void)?
    private(set) var lastCapturedImage: UIImage?

    override init() {
        super.init()
    }

    func start() {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .authorized:
            sessionQueue.async {
                self.configureSessionIfNeeded()
                if !self.session.isRunning {
                    self.session.startRunning()
                }
            }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                if granted {
                    self.sessionQueue.async {
                        self.configureSessionIfNeeded()
                        if !self.session.isRunning {
                            self.session.startRunning()
                        }
                    }
                } else {
                    DispatchQueue.main.async {
                        self.errorMessage = "Camera permission is required to scan cards."
                    }
                }
            }
        default:
            DispatchQueue.main.async {
                self.errorMessage = "Camera permission is denied. Enable it in Settings."
            }
        }
    }

    func stop() {
        sessionQueue.async {
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    func capturePhoto() {
        guard !isProcessing else { return }
        isProcessing = true
        let settings = AVCapturePhotoSettings()
        let delegate = SnapshotCaptureDelegate(
            onPhoto: { [weak self] data in
                self?.handlePhotoData(data)
            },
            onError: { [weak self] error in
                DispatchQueue.main.async {
                    self?.errorMessage = error.localizedDescription
                    self?.isProcessing = false
                }
            },
            onFinished: { [weak self] in
                self?.captureDelegate = nil
            }
        )
        captureDelegate = delegate
        photoOutput.capturePhoto(with: settings, delegate: delegate)
    }

    private func handlePhotoData(_ data: Data) {
        guard let image = UIImage(data: data),
              let cgImage = image.cgImage else {
            DispatchQueue.main.async {
                self.errorMessage = "Could not read the photo."
                self.isProcessing = false
            }
            return
        }

        lastCapturedImage = image
        recognizeText(in: cgImage)
    }

    private func configureSessionIfNeeded() {
        guard !isConfigured else { return }
        isConfigured = true
        configureSession()
    }

    private func configureSession() {
        session.beginConfiguration()
        session.sessionPreset = .photo

        guard let device = AVCaptureDevice.default(for: .video) else {
            DispatchQueue.main.async {
                self.errorMessage = "Camera is unavailable."
            }
            session.commitConfiguration()
            return
        }

        do {
            let input = try AVCaptureDeviceInput(device: device)
            if session.canAddInput(input) {
                session.addInput(input)
            }
        } catch {
            DispatchQueue.main.async {
                self.errorMessage = "Camera setup failed."
            }
            session.commitConfiguration()
            return
        }

        if session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
        } else {
            DispatchQueue.main.async {
                self.errorMessage = "Camera output setup failed."
            }
        }

        session.commitConfiguration()
    }

    func updateRecognitionLanguages(_ languages: [String]) {
        recognitionLanguages = languages
    }

    private func recognizeText(in cgImage: CGImage) {
        let request = VNRecognizeTextRequest { [weak self] request, error in
            DispatchQueue.main.async {
                defer { self?.isProcessing = false }

                if let error {
                    self?.errorMessage = error.localizedDescription
                    return
                }

                let observations = request.results as? [VNRecognizedTextObservation] ?? []
                let lines = observations
                    .sorted { left, right in
                        let yDelta = abs(left.boundingBox.midY - right.boundingBox.midY)
                        if yDelta > 0.02 {
                            return left.boundingBox.midY > right.boundingBox.midY
                        }
                        return left.boundingBox.minX < right.boundingBox.minX
                    }
                    .compactMap { $0.topCandidates(1).first?.string }

                if lines.isEmpty {
                    self?.errorMessage = "No text was recognized. Try again in better light."
                    return
                }

                self?.onRecognized?(lines)
            }
        }

        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = recognitionLanguages

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try handler.perform([request])
            } catch {
                DispatchQueue.main.async {
                    self.errorMessage = error.localizedDescription
                    self.isProcessing = false
                }
            }
        }
    }
}

final class SnapshotCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    private let onPhoto: (Data) -> Void
    private let onError: (Error) -> Void
    private let onFinished: () -> Void

    init(onPhoto: @escaping (Data) -> Void, onError: @escaping (Error) -> Void, onFinished: @escaping () -> Void) {
        self.onPhoto = onPhoto
        self.onError = onError
        self.onFinished = onFinished
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        defer { onFinished() }
        if let error {
            onError(error)
            return
        }

        guard let data = photo.fileDataRepresentation() else {
            onError(NSError(domain: "pokelookup.camera", code: -1, userInfo: [NSLocalizedDescriptionKey: "Could not read the photo."]))
            return
        }

        onPhoto(data)
    }
}
