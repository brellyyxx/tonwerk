import SwiftUI

actor Covers {
    static let shared = Covers()
    private let memory = NSCache<NSString, UIImage>()

    init() { memory.countLimit = 300 }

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
        memory.setObject(image, forKey: key as NSString)
        return image
    }
}

struct Cover: View {
    var id: String?
    var large = false
    var symbol = "music.note"
    var radius: CGFloat = 10
    @State private var image: UIImage?

    var body: some View {
        Color(.secondarySystemFill)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: symbol).font(.title2).foregroundStyle(.secondary)
                }
            }
            .clipShape(.rect(cornerRadius: radius))
            .accessibilityHidden(true)
            .task(id: id) {
                image = nil
                if let id { image = await Covers.shared.image(id, size: large ? 600 : 300) }
            }
    }
}
