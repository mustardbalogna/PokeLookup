import SwiftUI
import Combine

struct ContentView: View {
    @StateObject private var viewModel = SearchViewModel()
    @StateObject private var savedScansStore = SavedScansStore()
    @Environment(\.openURL) private var openURL
    @State private var showScanner = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                header
                searchControls
                statusArea
            }
            .padding()
            .navigationTitle("PokeLookup")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    NavigationLink {
                        SavedScansView(store: savedScansStore)
                    } label: {
                        Label("Saved", systemImage: "photo.on.rectangle")
                    }
                }
            }
            .sheet(isPresented: $showScanner) {
                SnapshotScannerView { name, setNumber, image, saveInApp, saveToPhotos, isJapanese in
                    viewModel.updateQuery(name: name, setNumber: setNumber, isJapanese: isJapanese)
                    if saveInApp, let image {
                        if savedScansStore.addScan(image: image, name: name, setNumber: setNumber) == nil {
                            viewModel.errorMessage = "Could not save the scan."
                        }
                    }
                    if saveToPhotos, let image {
                        Task {
                            let success = await savedScansStore.saveToPhotoLibrary(image)
                            if !success {
                                await MainActor.run {
                                    viewModel.errorMessage = "Could not save to Photos."
                                }
                            }
                        }
                    }
                    viewModel.openEbaySearch(using: openURL)
                    showScanner = false
                }
            }
        }
    }

    private var header: some View {
        VStack(spacing: 6) {
            Text("Scan a Pokemon card")
                .font(.title2)
                .fontWeight(.semibold)
            Text("Tap scan, confirm the query, then search eBay.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var searchControls: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Button {
                    if SnapshotScannerView.isAvailable {
                        showScanner = true
                    } else {
                        viewModel.errorMessage = "Camera is not available on this device."
                    }
                } label: {
                    Label("Scan", systemImage: "camera.viewfinder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    viewModel.openEbaySearch(using: openURL)
                } label: {
                    Label("Search", systemImage: "magnifyingglass")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(viewModel.query.isEmpty)
            }

            TextField("Card name, set, or number", text: $viewModel.query)
                .textFieldStyle(.roundedBorder)
        }
    }

    private var statusArea: some View {
        Group {
            if let message = viewModel.errorMessage {
                Text(message)
                    .foregroundStyle(.red)
            }
        }
    }
}

@MainActor
final class SearchViewModel: ObservableObject {
    @Published var query = ""
    @Published var errorMessage: String?

    func updateQueryFromScan(_ text: String) {
        let cleaned = text
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let name = bestNameLine(from: lines)
        let setNumber = extractSetNumber(from: lines)

        updateQuery(name: name ?? "", setNumber: setNumber ?? "")
        if query.isEmpty {
            query = cleaned
        }
    }

    func updateQuery(name: String, setNumber: String, isJapanese: Bool = false) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSet = setNumber.trimmingCharacters(in: .whitespacesAndNewlines)

        if !trimmedName.isEmpty && !trimmedSet.isEmpty {
            query = "\(trimmedName) \(trimmedSet)"
        } else if !trimmedName.isEmpty {
            query = trimmedName
        } else if !trimmedSet.isEmpty {
            query = trimmedSet
        } else {
            query = ""
        }

        if isJapanese, !query.isEmpty {
            query += " japanese"
        }
    }

    func openEbaySearch(using openURL: OpenURLAction) {
        errorMessage = nil
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        var webComponents = URLComponents(string: "https://www.ebay.com.au/sch/i.html")
        webComponents?.queryItems = [
            URLQueryItem(name: "_nkw", value: trimmed)
        ]

        guard let webUrl = webComponents?.url else {
            errorMessage = "Could not build the eBay search URL."
            return
        }

        openURL(webUrl)
    }

    private func extractSetNumber(from lines: [String]) -> String? {
        let patterns = [
            "\\b[a-zA-Z]{2,6}\\d{1,3}[a-zA-Z]?\\s*\\d{1,3}\\s*/\\s*\\d{1,3}\\b",
            "\\b\\d{1,3}\\s*/\\s*\\d{1,3}\\b"
        ]

        for line in lines.reversed() {
            for pattern in patterns {
                if let regex = try? NSRegularExpression(pattern: pattern),
                   let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) {
                    let range = Range(match.range, in: line)
                    return range.map { String(line[$0]) }
                }
            }
        }
        return nil
    }

    private func bestNameLine(from lines: [String]) -> String? {
        var bestLine: String?
        var bestScore = 0

        for line in lines {
            let letters = line.filter { $0.isLetter }.count
            let digits = line.filter { $0.isNumber }.count
            let lengthScore = min(line.count, 30)
            let score = (letters * 2) - (digits * 2) + lengthScore

            guard letters >= 3 else { continue }
            if score > bestScore {
                bestScore = score
                bestLine = line
            }
        }

        return bestLine
    }
}

struct ScanEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    var onConfirm: (String) -> Void

    init(text: String, onConfirm: @escaping (String) -> Void) {
        _text = State(initialValue: text)
        self.onConfirm = onConfirm
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Confirm search query") {
                    TextField("Pokemon card name", text: $text)
                }
            }
            .navigationTitle("Use Scan")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Search") {
                        dismiss()
                        onConfirm(text)
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
