import SwiftUI

actor Covers {
    static let shared = Covers()
    /// NSCache ist threadsicher, so können Views ohne Umweg über den Actor nachsehen.
    private static let memory: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 200_000_000
        return cache
    }()
    private static func key(_ id: String, _ size: Int) -> String { "\(fileKey(id))-\(size)" }
    static func cached(_ id: String, size: Int) -> UIImage? { memory.object(forKey: key(id, size) as NSString) }

    private var tones: [String: Tone] = [:]

    func tone(_ id: String?) async -> Tone? {
        guard let id else { return nil }
        if let hit = tones[id] { return hit }
        guard let image = await image(id, size: 300) else { return nil }
        let tone = Tone(image)
        tones[id] = tone
        return tone
    }

    /// Lädt aus Speicher, Festplatte oder vom Server. iOS räumt den Caches-Ordner bei Platzmangel selbst auf.
    func image(_ id: String, size: Int) async -> UIImage? {
        let key = Self.key(id, size)
        if let hit = Self.cached(id, size: size) { return hit }
        let file = Folder.covers.appending(path: key)
        var data = try? Data(contentsOf: file)
        if data == nil {
            let (api, offline) = await (Store.shared.api, Store.shared.isOffline)
            guard let api, !offline, let (body, response) = try? await URLSession.shared.data(from: api.cover(id, size: size)),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            data = body
        }
        // Hier entpacken, sonst macht es der Hauptthread mitten im Scrollen.
        guard let data, let packed = UIImage(data: data), let image = await packed.byPreparingForDisplay() else { return nil }
        if !FileManager.default.fileExists(atPath: file.path) { try? data.write(to: file, options: .atomic) }
        Self.memory.setObject(image, forKey: key as NSString, cost: Int(image.size.width * image.size.height * 4))
        return image
    }
}

struct Cover: View {
    var id: String?
    var large = false
    /// Kantenlänge in Pixeln, große Cover immer 1000.
    var size = 300
    var symbol = "music.note"
    var radius: CGFloat = 12
    @State private var image: UIImage?

    var body: some View {
        LinearGradient(colors: [Color(.systemGray4), Color(.systemGray5)], startPoint: .top, endPoint: .bottom)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                // Bis die passende Größe da ist, füllt eine schon geladene kleinere die Fläche.
                if let shown = image ?? id.flatMap({ id in [600, 300].lazy.compactMap { Covers.cached(id, size: $0) }.first }) {
                    Image(uiImage: shown).resizable().scaledToFill().transition(.opacity)
                } else {
                    Image(systemName: symbol).font(large ? .system(size: 64, weight: .semibold) : .title2).foregroundStyle(.tertiary)
                }
            }
            .clipShape(.rect(cornerRadius: radius))
            // Haarlinie, damit dunkle Cover auf dunklem Grund eine Kante behalten.
            .overlay { if radius > 0 { RoundedRectangle(cornerRadius: radius).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5) } }
            .accessibilityHidden(true)
            .task(id: id) {
                let size = large ? 1000 : size
                guard let id else { image = nil; return }
                if let hit = Covers.cached(id, size: size) { image = hit; return }
                image = nil
                let new = await Covers.shared.image(id, size: size)
                if !Task.isCancelled { withAnimation(.easeOut(duration: 0.25)) { image = new } }
            }
    }
}
