import SwiftUI

actor Covers {
    static let shared = Covers()
    private let memory = NSCache<NSString, UIImage>()

    private var tones: [String: Tone] = [:]

    init() { memory.totalCostLimit = 150_000_000 }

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
        let key = "\(fileKey(id))-\(size)"
        if let hit = memory.object(forKey: key as NSString) { return hit }
        let file = Folder.covers.appending(path: key)
        var data = try? Data(contentsOf: file)
        if data == nil {
            let (api, offline) = await (Store.shared.api, Store.shared.isOffline)
            guard let api, !offline, let (body, response) = try? await URLSession.shared.data(from: api.cover(id, size: size)),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            data = body
        }
        guard let data, let image = UIImage(data: data) else { return nil }
        if !FileManager.default.fileExists(atPath: file.path) { try? data.write(to: file, options: .atomic) }
        memory.setObject(image, forKey: key as NSString, cost: Int(image.size.width * image.size.height * 4))
        return image
    }
}

struct Cover: View {
    var id: String?
    var large = false
    var symbol = "music.note"
    var radius: CGFloat = 12
    @State private var image: UIImage?

    var body: some View {
        // Ohne Cover in der Akzentfarbe statt Grau.
        Rectangle().fill(.tint.opacity(0.22)).background(Color(.secondarySystemBackground))
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: symbol).font(large ? .system(size: 64, weight: .semibold) : .title2).foregroundStyle(.tint)
                }
            }
            .clipShape(.rect(cornerRadius: radius))
            // Haarlinie, damit dunkle Cover auf dunklem Grund eine Kante behalten.
            .overlay { if radius > 0 { RoundedRectangle(cornerRadius: radius).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5) } }
            .accessibilityHidden(true)
            .task(id: id) {
                image = nil
                if let id { image = await Covers.shared.image(id, size: large ? 1000 : 300) }
            }
    }
}
