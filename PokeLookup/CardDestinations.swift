import Foundation
import SwiftUI
import WebKit

struct CardDestinations: View {
    let card: CardMatch
    let collectrID: Int?
    let chartID: String?
    let loadingGuide: Bool

    private enum Action { case priceCharting, both }
    @Environment(\.openURL) private var openURL
    @State private var opening: Action?
    @State private var comparison: Comparison?
    @State private var chartURL: URL?

    private var collectrURL: URL {
        MarketLinks.collectr(card.query, productID: collectrID)
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Link(destination: collectrURL) {
                    destination("Collectr", subtitle: loadingGuide ? "Finding card…" :
                                (collectrID == nil ? "Search" : "Open card"))
                }
                .disabled(loadingGuide || opening != nil)
                Button { opening = .priceCharting } label: {
                    destination("PriceCharting", subtitle: opening == .priceCharting ? "Opening…" : "Open")
                }
                .disabled(opening != nil)
            }
            .buttonStyle(.bordered)
            Button { opening = .both } label: {
                Label(opening == .both ? "Opening both…" : "Open both",
                      systemImage: "rectangle.on.rectangle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(loadingGuide || opening != nil)
        }
        .task(id: opening) {
            guard let action = opening else { return }
            let url: URL
            if let chartURL, chartID == nil {
                url = chartURL
            } else {
                url = await MarketLinks.resolveChart(for: card, productID: chartID)
            }
            guard !Task.isCancelled else { return }
            chartURL = url
            opening = nil
            if action == .both {
                comparison = Comparison(card: card, collectr: collectrURL, chart: url)
            } else {
                openURL(url)
            }
        }
        .fullScreenCover(item: $comparison) { links in
            ComparisonView(links: links)
        }
    }

    private func destination(_ title: String, subtitle: String) -> some View {
        VStack(spacing: 3) {
            Text(title).font(.subheadline.bold())
            Label(subtitle, systemImage: "arrow.up.right").font(.caption)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .minimumScaleFactor(0.8)
    }
}

private struct Comparison: Identifiable {
    let card: CardMatch
    let collectr: URL
    let chart: URL
    var id: String { card.id }
}

private struct ComparisonView: View {
    let links: Comparison
    @Environment(\.dismiss) private var dismiss
    @State private var showingChart = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                Picker("Card page", selection: $showingChart) {
                    Text("Collectr").tag(false)
                    Text("PriceCharting").tag(true)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                // Keep both pages mounted so switching tabs preserves scroll position.
                ZStack {
                    CardPage(url: links.collectr,
                             search: MarketLinks.collectr(links.card.query, productID: nil))
                        .opacity(showingChart ? 0 : 1)
                        .allowsHitTesting(!showingChart)
                        .accessibilityHidden(showingChart)
                    CardPage(url: links.chart,
                             search: MarketLinks.chart(links.card.guideQuery, productID: nil))
                        .opacity(showingChart ? 1 : 0)
                        .allowsHitTesting(showingChart)
                        .accessibilityHidden(!showingChart)
                }
            }
            .navigationTitle(links.card.query)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Link(destination: showingChart ? links.chart : links.collectr) {
                        Label("Open externally", systemImage: "arrow.up.right.square")
                    }
                }
            }
        }
    }
}

private struct CardPage: View {
    let url: URL
    let search: URL
    @State private var loading = true
    @State private var failed = false

    var body: some View {
        ZStack {
            CardWebView(url: url) { success in
                loading = false
                failed = !success
            }
            if loading { ProgressView("Loading card…").padding().background(.regularMaterial) }
            if failed {
                VStack(spacing: 12) {
                    Text("Couldn’t load the card page.")
                    Link("Search for this card", destination: search)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.background)
            }
        }
    }
}

private struct CardWebView: UIViewRepresentable {
    let url: URL
    let finished: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finished) }

    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView()
        view.navigationDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = true
        view.load(URLRequest(url: url))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let finished: (Bool) -> Void
        init(_ finished: @escaping (Bool) -> Void) { self.finished = finished }

        func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                     decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            if response.isForMainFrame, let http = response.response as? HTTPURLResponse, http.statusCode >= 400 {
                decisionHandler(.cancel)
                finished(false)
            } else {
                decisionHandler(.allow)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finished(true) }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if (error as? URLError)?.code != .cancelled { finished(false) }
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: Error) {
            if (error as? URLError)?.code != .cancelled { finished(false) }
        }
    }
}
