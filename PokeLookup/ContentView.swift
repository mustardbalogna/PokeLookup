import SwiftUI
import Combine

struct ContentView: View {
    @StateObject private var viewModel = SearchViewModel()
    @StateObject private var savedScansStore = SavedScansStore()
    @StateObject private var market = MarketStore()
    @Environment(\.openURL) private var openURL
    @State private var showScanner = false
    @State private var showBinder = false
    @State private var showPrices = false
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    header
                    searchControls
                    statusArea
                }
                .padding()
            }
            .navigationTitle("PokeLookup")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { showSettings = true } label: {
                        Label("Currency and price sources", systemImage: "slider.horizontal.3")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    NavigationLink {
                        SavedScansView(store: savedScansStore, market: market)
                    } label: {
                        Label("Saved", systemImage: "photo.on.rectangle")
                    }
                }
            }
            .fullScreenCover(isPresented: $showBinder) { BinderView(store: market) }
            .sheet(isPresented: $showSettings) { MarketSettings(store: market) }
            .sheet(isPresented: $showPrices, onDismiss: { market.cancelPending() }) {
                let query = viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines)
                let name = query.replacingOccurrences(of: #"\s*#?\d{1,3}\s*/\s*\d{1,3}\s*$"#,
                                                      with: "", options: .regularExpression)
                CardMarketView(store: market, name: name, printed: name == query ? "" : query)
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
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "square.grid.3x3.fill")
                    .font(.system(size: 36)).foregroundStyle(.mint)
                Spacer()
                Label("Live prices", systemImage: "viewfinder")
                    .font(.caption.bold()).foregroundStyle(.mint)
            }
            Text("Scan a binder").font(.title.bold())
            Text("Frame an upright page of English cards. Tap a price to see price guides and eBay listings.")
                .font(.subheadline).foregroundStyle(.white.opacity(0.85))
            Button {
                if SnapshotScannerView.isAvailable {
                    viewModel.errorMessage = nil
                    showBinder = true
                } else {
                    viewModel.errorMessage = "Use a device with a camera or check prices below."
                }
            } label: {
                Label("Open binder camera", systemImage: "camera.viewfinder")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(.mint)
            .foregroundStyle(.black)
        }
        .padding(22)
        .foregroundStyle(.white)
        .background(LinearGradient(colors: [Color(red: 0.05, green: 0.24, blue: 0.26),
                                             Color(red: 0.05, green: 0.10, blue: 0.17)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 24))
    }

    private var searchControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("One card").font(.title3.bold())
            TextField("Name and number, e.g. Pikachu 58/102", text: $viewModel.query)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
            Button {
                showPrices = true
            } label: {
                Label("Check prices", systemImage: "chart.bar.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            HStack(spacing: 12) {
                Button {
                    if SnapshotScannerView.isAvailable {
                        showScanner = true
                    } else {
                        viewModel.errorMessage = "Camera is not available on this device."
                    }
                } label: {
                    Label("Snapshot", systemImage: "camera")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button {
                    viewModel.openEbaySearch(using: openURL)
                } label: {
                    Label("eBay", systemImage: "magnifyingglass")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(viewModel.query.isEmpty)
            }

            Text("Use Snapshot to save an English or Japanese card.")
                .font(.footnote).foregroundStyle(.secondary)
            Divider().padding(.vertical, 4)
            Button { showSettings = true } label: {
                Label("Currency and price sources",
                      systemImage: "slider.horizontal.3")
            }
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

        openURL(MarketLinks.ebay(trimmed, sold: false))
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
