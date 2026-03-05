@preconcurrency import Foundation

actor PokemonNameIndex {
    static let shared = PokemonNameIndex()

    private let fileManager = FileManager.default
    private let fileURL: URL
    private var jpToEn: [String: String] = [:]
    private var isLoaded = false
    private var isBuilding = false

    init() {
        let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first
        let baseURL = documents ?? URL(fileURLWithPath: NSTemporaryDirectory())
        fileURL = baseURL.appendingPathComponent("pokemon-name-index.json")
    }

    func ensureIndex() async {
        if isLoaded, !jpToEn.isEmpty { return }
        if isBuilding { return }
        isBuilding = true
        defer { isBuilding = false }

        if loadFromDisk() {
            return
        }

        await buildFromPokeAPI()
    }

    func isReady() -> Bool {
        !jpToEn.isEmpty
    }

    func filterJapaneseCandidates(_ candidates: [String]) -> [String] {
        let matches = candidates.filter { candidate in
            let key = normalizeJapanese(candidate)
            return !key.isEmpty && jpToEn[key] != nil
        }
        return matches
    }

    func englishName(forJapanese candidate: String) -> String? {
        let key = normalizeJapanese(candidate)
        guard !key.isEmpty else { return nil }
        return jpToEn[key]
    }

    private func loadFromDisk() -> Bool {
        guard let data = try? Data(contentsOf: fileURL) else {
            return false
        }
        if let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            jpToEn = decoded
            isLoaded = true
            return true
        }
        return false
    }

    private func saveToDisk() {
        if let data = try? JSONEncoder().encode(jpToEn) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    private func buildFromPokeAPI() async {
        guard let listURL = URL(string: "https://pokeapi.co/api/v2/pokemon-species?limit=2000") else {
            return
        }

        do {
            let (data, response) = try await URLSession.shared.data(from: listURL)
            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode) else {
                return
            }

            let list = try await MainActor.run {
                try JSONDecoder().decode(SpeciesListResponse.self, from: data)
            }
            let items = list.results
            if items.isEmpty { return }

            let maxConcurrent = 12
            var iterator = items.makeIterator()
            var newMap: [String: String] = [:]

            await withTaskGroup(of: (String?, String?).self) { group in
                for _ in 0..<min(maxConcurrent, items.count) {
                    if let item = iterator.next() {
                        group.addTask {
                            await fetchLocalizedNames(urlString: item.url)
                        }
                    }
                }

                while let result = await group.next() {
                    let (jp, en) = result
                    if let jp, let en {
                        let key = normalizeJapanese(jp)
                        if !key.isEmpty {
                            newMap[key] = en
                        }
                    }

                    if let item = iterator.next() {
                        group.addTask {
                            await fetchLocalizedNames(urlString: item.url)
                        }
                    }
                }
            }

            if !newMap.isEmpty {
                jpToEn = newMap
                isLoaded = true
                saveToDisk()
            }
        } catch {
            return
        }
    }

    private func normalizeJapanese(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let scalars = trimmed.unicodeScalars.filter { scalar in
            let value = scalar.value
            return (0x3040...0x309F).contains(value) ||
                (0x30A0...0x30FF).contains(value) ||
                (0x4E00...0x9FFF).contains(value) ||
                scalar == "ー"
        }
        return String(String.UnicodeScalarView(scalars))
    }
}

private struct SpeciesListResponse: Decodable {
    let results: [SpeciesListItem]
}

private struct SpeciesListItem: Decodable {
    let name: String
    let url: String
}

private struct SpeciesResponse: Decodable {
    let names: [LocalizedName]
}

private struct LocalizedName: Decodable {
    let name: String
    let language: NamedLanguage
}

private struct NamedLanguage: Decodable {
    let name: String
}

private func fetchLocalizedNames(urlString: String) async -> (String?, String?) {
    guard let url = URL(string: urlString) else { return (nil, nil) }
    do {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            return (nil, nil)
        }

        let species = try await MainActor.run {
            try JSONDecoder().decode(SpeciesResponse.self, from: data)
        }
        var english: String?
        var japanese: String?
        for entry in species.names {
            if entry.language.name == "en" {
                english = entry.name
            } else if entry.language.name == "ja-Hrkt" {
                japanese = entry.name
            }
        }

        return (japanese, english)
    } catch {
        return (nil, nil)
    }
}
