import SwiftUI
import UIKit

struct BinderView: View {
    @ObservedObject var store: MarketStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var layout = BinderLayout.auto
    @State private var frame = BinderFrame()
    @State private var held = false
    @State private var selection: Pocket?
    @State private var corrections = [UUID: CardMatch]()
    @State private var decisions = [UUID: Identification]()
    @State private var failures = Set<UUID>()
    @State private var error: String?
    @State private var settings = false

    private var visible: Set<String> {
        Set(frame.pockets.compactMap { match(for: $0)?.id })
    }

    private func match(for pocket: Pocket) -> CardMatch? {
        if let corrected = corrections[pocket.id] { return corrected }
        guard let decision = decisions[pocket.id], decision.read == pocket.stable else { return nil }
        return decision.automatic
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
                    .accessibilityLabel("Close binder")
                Spacer()
                Image(systemName: held ? "pause.circle.fill" : "viewfinder.circle.fill")
                    .foregroundStyle(.mint)
                Text(held ? "Page held" : "Live binder").font(.headline)
                Spacer()
                Button { settings = true } label: { Image(systemName: "slider.horizontal.3").font(.title2) }
                    .accessibilityLabel("Currency and price sources")
            }
            .padding(.horizontal)
            Picker("Page layout", selection: $layout) {
                ForEach(BinderLayout.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .disabled(held)
            GeometryReader { proxy in
                ZStack {
                    BinderCamera(layout: layout, running: !held && !settings && scenePhase == .active) { next in
                        if !held && next.layout == layout { frame = next }
                    } onError: { error = $0 }
                    if held, let image = frame.image {
                        Image(decorative: image, scale: 1)
                            .resizable()
                    }
                    ForEach(frame.pockets) { pocket in
                        overlay(pocket, size: proxy.size)
                    }
                    if let error {
                        VStack(spacing: 16) {
                            Text(error).multilineTextAlignment(.center)
                            Link("Open Settings", destination: URL(string: UIApplication.openSettingsURLString)!)
                                .buttonStyle(.borderedProminent)
                        }
                        .padding().background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
                    }
                }
                .clipped()
            }
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(frame.pockets.filter { match(for: $0) != nil }.count) matched")
                        .font(.headline.monospacedDigit())
                    Text(hint).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    if held {
                        clearPage()
                        held = false
                    } else { held = true }
                } label: {
                    Label(held ? "Resume" : "Hold", systemImage: held ? "play.fill" : "pause.fill")
                }
                .disabled(frame.image == nil)
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(.mint)
                .foregroundStyle(.black)
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
        .padding(.top, 8)
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .tint(.mint)
        .onChange(of: layout) { _ in clearPage() }
        .onChange(of: scenePhase) { phase in
            if phase != .active && !held { clearPage() }
        }
        .onChange(of: visible) { ids in store.cancelPending(except: ids) }
        .onChange(of: frame.pockets.map(\.id)) { ids in
            decisions = decisions.filter { ids.contains($0.key) }
            failures.formIntersection(ids)
        }
        .onDisappear { store.cancelPending() }
        .sheet(isPresented: $settings) { MarketSettings(store: store) }
        .sheet(item: $selection) { pocket in
            let card = match(for: pocket)
            let decision = decisions[pocket.id]
            let choices = decision?.read == pocket.stable ? decision?.candidates : nil
            CardMarketView(store: store, name: card?.name ?? pocket.read?.name ?? "",
                           printed: card?.printed ?? pocket.read?.fraction ?? "", selection: card,
                           choices: card == nil ? choices : nil) { _, match in
                corrections[pocket.id] = match
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    private var hint: String {
        if held { return "Tap any pocket to check or correct it." }
        if layout == .auto && frame.pockets.isEmpty { return "Keep cards upright or try a grid." }
        if visible.isEmpty { return "Align the cards and hold steady." }
        return "Tap for price guides and eBay links"
    }

    private func clearPage() {
        frame = BinderFrame()
        corrections.removeAll()
        decisions.removeAll()
        failures.removeAll()
        error = nil
    }

    private func overlay(_ pocket: Pocket, size: CGSize) -> some View {
        let sx = size.width / max(frame.size.width, 1)
        let sy = size.height / max(frame.size.height, 1)
        let rect = pocket.rect.applying(CGAffineTransform(scaleX: sx, y: sy))
        let card = match(for: pocket)
        let report = card.flatMap { store.reports[$0.id] }
        let price = report?.overlay
        return Button {
            held = true
            selection = pocket
        } label: {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(card != nil ? Color.mint : Color.white.opacity(0.62),
                                  style: StrokeStyle(lineWidth: 1.6, dash: card == nil ? [5, 4] : []))
                VStack(spacing: 1) {
                    if let price {
                        Text(store.display(price.price).label).font(.subheadline.bold().monospacedDigit())
                            .foregroundStyle(.mint)
                        Text(price.source).font(.caption2)
                    } else {
                        Text(status(pocket, report: report)).font(.caption.bold())
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.55)
                .foregroundStyle(.white)
                .padding(.horizontal, 4).padding(.vertical, 5)
                .frame(maxWidth: .infinity)
                .background(.black.opacity(0.83), in: RoundedRectangle(cornerRadius: 6))
                .padding(3)
            }
            .frame(width: rect.width, height: rect.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(card?.name ?? "Card") \(price.map { store.display($0.price).label } ?? "Check details")")
        .position(x: rect.midX, y: rect.midY)
        .task(id: pocket.stable) {
            guard let read = pocket.stable, decisions[pocket.id]?.read != read else { return }
            failures.remove(pocket.id)
            do {
                let result = try await ArtworkIndex.shared.identify(read, sample: pocket.artwork)
                try Task.checkCancellation()
                decisions[pocket.id] = result
            } catch {
                if !Task.isCancelled { failures.insert(pocket.id) }
            }
        }
        .task(id: "\(card?.id ?? "")-\(store.revision)") {
            guard let card else { return }
            while !Task.isCancelled {
                store.load(card)
                do { try await Task.sleep(nanoseconds: 300_000_000_000) }
                catch { return }
            }
        }
    }

    private func status(_ pocket: Pocket, report: MarketReport?) -> String {
        if let report { return report.loading.isEmpty ? "See prices" : "Pricing…" }
        guard let read = pocket.stable else { return held ? "Edit" : "Reading…" }
        if failures.contains(pocket.id) { return "Retry" }
        guard let decision = decisions[pocket.id], decision.read == read else { return "Matching…" }
        return decision.candidates.isEmpty ? "Check card" : "Compare"
    }
}
