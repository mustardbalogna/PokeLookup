import SwiftUI

struct MarketSettings: View {
    @ObservedObject var store: MarketStore
    @Environment(\.dismiss) private var dismiss
    @State private var currency: DisplayCurrency
    @State private var useCollectr: Bool
    @State private var useChart: Bool
    @State private var chart: String
    @State private var failed = false

    init(store: MarketStore) {
        self.store = store
        _currency = State(initialValue: store.currency)
        _useCollectr = State(initialValue: store.useCollectr)
        _useChart = State(initialValue: store.useChart)
        _chart = State(initialValue: ProviderKey.chart.read())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Display currency", selection: $currency) {
                        ForEach(DisplayCurrency.allCases, id: \.self) { option in
                            Text(option.label).tag(option)
                        }
                    }
                    .pickerStyle(.navigationLink)
                    if currency != .original {
                        Button("Refresh exchange rates") { store.requestRates(force: true) }
                            .disabled(store.fetchingRates)
                    }
                } header: {
                    Text("Currency")
                } footer: {
                    Text(store.rateNote(for: currency))
                }
                Section {
                    Toggle("Collectr", isOn: $useCollectr)
                    Toggle("PriceCharting", isOn: $useChart)
                } header: {
                    Text("Automatic lookups")
                } footer: {
                    Text("The camera prefers Collectr’s market price, then PriceCharting’s ungraded price, then TCGdex. Lookups send the matched product ID or card URL to each enabled site. Use only where permitted by the provider.")
                }
                Section("Included") {
                    Label("TCGdex price guide", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.teal)
                    Text("TCGplayer market prices in USD and Cardmarket trends in EUR appear where available. No account needed.")
                }
                Section("External links") {
                    Text("Open eBay Australia with the card name and number filled in. External pages use their own currency settings.")
                }
                Section {
                    SecureField("PriceCharting token", text: $chart)
                    Link("PriceCharting API access", destination: URL(string: "https://www.pricecharting.com/api-documentation")!)
                } header: {
                    Text("PriceCharting · USD")
                } footer: {
                    Text("Optional. A subscription token switches PriceCharting lookups from the public card page to the API.")
                }
                Section {
                    Text("Camera images stay on this device. PokeLookup sends card lookups to TCGdex and enabled services. The PriceCharting token is stored in Keychain on this device. Clear it and save to disconnect.")
                    if failed { Text("Couldn’t save the token. Please try again.").foregroundStyle(.red) }
                }
            }
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .navigationTitle("Price settings")
            .navigationBarTitleDisplayMode(.inline)
            .task { store.requestRates() }
            .onChange(of: currency) { choice in
                if choice != .original && store.currency == .original && store.rates?.isUsable != true {
                    store.requestRates(force: true)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let changed = chart != ProviderKey.chart.read()
                        guard !changed || ProviderKey.chart.save(chart) else { failed = true; return }
                        store.configure(currency: currency, collectr: useCollectr, chart: useChart, keyChanged: changed)
                        dismiss()
                    }
                }
            }
        }
    }
}
