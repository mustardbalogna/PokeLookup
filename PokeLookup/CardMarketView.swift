import SwiftUI

struct CardMarketView: View {
    @ObservedObject var store: MarketStore
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var printed: String
    @State private var read: CardRead?
    @State private var selected: CardMatch?
    @State private var choices: [CardMatch]?
    @State private var editing: Bool
    @State private var showSettings = false
    var onCorrection: ((CardRead, CardMatch) -> Void)?

    init(store: MarketStore, name: String, printed: String, selection: CardMatch? = nil,
         choices: [CardMatch]? = nil,
         onCorrection: ((CardRead, CardMatch) -> Void)? = nil) {
        self.store = store
        let read = CardRead(name: name, printed: printed)
        _name = State(initialValue: name)
        _printed = State(initialValue: printed)
        _read = State(initialValue: read)
        _selected = State(initialValue: selection)
        _choices = State(initialValue: choices)
        _editing = State(initialValue: read == nil && choices?.isEmpty != false)
        self.onCorrection = onCorrection
    }

    private var match: CardMatch? {
        if let selected { return selected }
        return choices == nil ? read.flatMap { store.matches[$0]?.unique } : nil
    }
    private var report: MarketReport { match.flatMap { store.reports[$0.id] } ?? MarketReport() }
    private var query: String { match?.query ?? read?.query ?? "\(name) \(printed)" }

    var body: some View {
        NavigationStack {
            List {
                if editing { editor }
                else if let match {
                    identity(match)
                    analysis
                } else if let choices {
                    Section("Confirm the artwork and set") {
                        Button("Edit name or number") { editing = true }
                        if choices.isEmpty { Text("No matching print found.") }
                        ForEach(choices) { card in
                            Button {
                                selected = card
                                name = card.name
                                printed = card.printed
                                read = CardRead(name: name, printed: printed)
                                self.choices = nil
                            } label: {
                                CardCandidateRow(card: card)
                            }
                        }
                    }
                } else if let read {
                    results(read)
                }
                if !editing {
                    ebayLinks
                    if match == nil { searchLinks }
                }
            }
            .navigationTitle("Card prices")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { showSettings = true } label: { Label("Currency and price sources", systemImage: "slider.horizontal.3") }
                }
            }
            .task(id: choices == nil && selected == nil ? read : nil) {
                if let read, choices == nil, selected == nil { await store.resolve(read) }
            }
            .task(id: match) {
                if let match, let read {
                    onCorrection?(read, match)
                    store.load(match)
                }
            }
            .onChange(of: store.revision) { _ in
                if let match { store.load(match) }
            }
            .sheet(isPresented: $showSettings) { MarketSettings(store: store) }
        }
    }

    private var editor: some View {
        Section {
            TextField("Card name, e.g. Charizard ex", text: $name)
                .autocorrectionDisabled()
            TextField("Printed number, e.g. 199/165", text: $printed)
                .keyboardType(.numbersAndPunctuation)
            Button("Check prices") {
                selected = nil
                choices = nil
                read = CardRead(name: name, printed: printed)
                editing = false
            }
            .disabled(CardRead(name: name, printed: printed) == nil)
        } header: { Text("English card") } footer: {
            Text("Enter both numbers from the bottom of the card. Include any suffix such as ex, V or VMAX.")
        }
    }

    @ViewBuilder
    private func results(_ read: CardRead) -> some View {
        Section(read.query) {
            switch store.matches[read] ?? .searching {
            case .searching: ProgressView("Checking the catalogue…")
            case .failed:
                Text("Couldn’t reach the card catalogue.")
                Button("Retry") { Task { await store.resolve(read, retry: true) } }
            case .found(let cards):
                if cards.isEmpty {
                    Text("No matching print found. Check the spelling and both numbers.")
                } else {
                    Text("Choose the set printed on your card.")
                    ForEach(cards) { card in
                        Button { selected = card } label: {
                            CardCandidateRow(card: card)
                        }
                    }
                }
            }
            Button("Edit card") { editing = true }
        }
    }

    private func identity(_ card: CardMatch) -> some View {
        Section {
            HStack(spacing: 16) {
                if let image = card.image {
                    AsyncImage(url: image) { phase in
                        if let art = phase.image { art.resizable().scaledToFit() }
                        else { Image(systemName: "rectangle.portrait").foregroundStyle(.secondary) }
                    }
                    .frame(width: 72, height: 100)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(card.name).font(.title2.bold())
                    Text(card.set).foregroundStyle(.secondary)
                    Text(card.printed).monospacedDigit().font(.caption.bold())
                }
            }
            CardDestinations(card: card, collectrID: report.guide?.productID,
                             chartID: report.product?.id, loadingGuide: report.loading.contains(.guide))
                .id(card.id)
            Button("Correct card or set") { editing = true }
            Button { store.load(card, refresh: true) } label: {
                Label("Refresh prices", systemImage: "arrow.clockwise")
            }
            .disabled(!report.loading.isEmpty)
        }
    }

    @ViewBuilder
    private var analysis: some View {
        Section {
            if let price = report.collectrPrice {
                priceRow("Collectr · Market", price)
            }
            if let price = report.chartPrice {
                priceRow("PriceCharting · Ungraded", price)
            }
            if let guide = report.guide {
                ForEach(guide.prices, id: \.0) { source, price in
                    priceRow(source, price)
                }
            }
            forStatus(.collectr)
            forStatus(.chart)
            forStatus(.guide)
            if report.overlay == nil, report.loading.isEmpty {
                Text("No guide price for this print.").foregroundStyle(.secondary)
            }
        } header: { Text("Price guides") } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text(store.rateNote(for: store.currency))
                Text("TCGplayer and Cardmarket via TCGdex. Check the card’s finish and condition separately.")
            }
        }
    }

    private func priceRow(_ source: String, _ original: Money) -> some View {
        let displayed = store.display(original)
        return LabeledContent {
            VStack(alignment: .trailing, spacing: 3) {
                Text(displayed.label).monospacedDigit().bold().foregroundStyle(.primary)
                if displayed.currency != original.currency {
                    Text(original.label).font(.caption).foregroundStyle(.secondary)
                }
            }
        } label: {
            Text(source)
        }
    }

    @ViewBuilder
    private func forStatus(_ feed: Feed) -> some View {
        if report.loading.contains(feed) {
            ProgressView("Updating \(feed.rawValue)…").font(.caption)
        } else if let error = report.errors[feed] {
            Text("\(feed.rawValue) · \(error)").font(.caption).foregroundStyle(.secondary)
        } else if let date = report.checked[feed] {
            HStack {
                Text("\(feed.rawValue) checked")
                Spacer()
                Text(date, style: .time)
            }.font(.caption).foregroundStyle(.secondary)
        }
    }

    private var ebayLinks: some View {
        Section {
            Link(destination: MarketLinks.ebay(query, sold: false)) {
                Label("View eBay listings", systemImage: "arrow.up.right.square")
            }
            Link("View sold listings", destination: MarketLinks.ebay(query, sold: true))
        } header: { Text("eBay Australia") } footer: {
            Text("Search for \(query)")
        }
    }

    private var searchLinks: some View {
        Section("Search for this card") {
            Link("Search Collectr", destination: MarketLinks.collectr(query, productID: nil))
            Link("Search PriceCharting", destination: MarketLinks.chart(query, productID: nil))
        }
    }
}

struct CardCandidateRow: View {
    let card: CardMatch

    var body: some View {
        HStack {
            AsyncImage(url: card.image) { image in
                image.resizable().scaledToFit()
            } placeholder: { Image(systemName: "rectangle.portrait") }
            .frame(width: 64, height: 90)
            VStack(alignment: .leading) {
                Text(card.name).bold()
                Text("\(card.set) · \(card.printed)").font(.caption)
            }
        }
    }
}
