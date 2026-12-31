import SwiftUI

struct SavedScansView: View {
    @ObservedObject var store: SavedScansStore
    @ObservedObject var market: MarketStore
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            Group {
                if store.scans.isEmpty {
                    emptyState
                } else {
                    List {
                        ForEach(store.scans) { scan in
                            NavigationLink {
                                SavedScanDetailView(scan: scan, store: store, market: market)
                            } label: {
                                SavedScanRow(scan: scan, store: store)
                            }
                        }
                        .onDelete(perform: store.deleteScans)
                    }
                }
            }
            .navigationTitle("Saved Scans")
            .toolbar {
                EditButton()
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "photo")
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
            Text("No saved scans")
                .font(.headline)
            Text("Capture a card to save it here.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

struct SavedScanRow: View {
    let scan: SavedScan
    @ObservedObject var store: SavedScansStore

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let image = store.image(for: scan) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Color.gray.opacity(0.2)
                        .overlay(Image(systemName: "photo"))
                }
            }
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 4) {
                Text(scan.name.isEmpty ? "Unknown name" : scan.name)
                    .font(.headline)
                if !scan.setNumber.isEmpty {
                    Text(scan.setNumber)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Text(scan.createdAt, style: .date)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct SavedScanDetailView: View {
    let scan: SavedScan
    @ObservedObject var store: SavedScansStore
    @ObservedObject var market: MarketStore
    @State private var showPrices = false
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var isSavingToPhotos = false
    @State private var photoSaveMessage: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let image = store.image(for: scan) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .padding(.horizontal)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text(scan.name.isEmpty ? "Unknown name" : scan.name)
                        .font(.title2)
                        .fontWeight(.semibold)
                    if !scan.setNumber.isEmpty {
                        Text("Set: \(scan.setNumber)")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)

                if let message = photoSaveMessage {
                    Text(message)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                }

                Button("Check English card prices") { showPrices = true }
                    .buttonStyle(.borderedProminent)
                    .sheet(isPresented: $showPrices, onDismiss: { market.cancelPending() }) {
                        CardMarketView(store: market, name: scan.name, printed: scan.setNumber)
                    }
                Button("Search eBay") {
                    openEbaySearch()
                }
                .buttonStyle(.borderedProminent)
                .padding(.horizontal)

                Button(isSavingToPhotos ? "Saving..." : "Save to Photos") {
                    saveToPhotos()
                }
                .buttonStyle(.bordered)
                .padding(.horizontal)
                .disabled(isSavingToPhotos)

                Button("Delete Scan", role: .destructive) {
                    store.deleteScan(scan)
                    dismiss()
                }
                .padding(.horizontal)
            }
            .padding(.vertical)
        }
        .navigationTitle("Saved Scan")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func openEbaySearch() {
        let trimmedName = scan.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSet = scan.setNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        let query = [trimmedName, trimmedSet].filter { !$0.isEmpty }.joined(separator: " ")
        guard !query.isEmpty else { return }

        openURL(MarketLinks.ebay(query, sold: false))
    }

    private func saveToPhotos() {
        guard let image = store.image(for: scan) else { return }
        isSavingToPhotos = true
        photoSaveMessage = nil
        Task {
            let success = await store.saveToPhotoLibrary(image)
            await MainActor.run {
                isSavingToPhotos = false
                photoSaveMessage = success ? "Saved to Photos." : "Could not save to Photos."
            }
        }
    }
}
