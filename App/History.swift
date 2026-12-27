import Charts
import SwiftUI

/// Hörverlauf auf dem Gerät und Meldungen, die der Server noch nicht bekommen hat.
@MainActor @Observable
final class History {
    static let shared = History()
    struct Play: Codable { var id, title, artist: String; var cover: String?; var date: Date; var seconds: Int }
    private struct Report: Codable { var id: String; var time: Int }

    private(set) var plays: [Play] = Folder.load([Play].self, "history.json") ?? []
    private var reports: [Report] = Folder.load([Report].self, "scrobbles.json") ?? []
    @ObservationIgnored private var sending = false
    var openReports: Int { reports.count }

    func record(_ song: Song) {
        plays.append(Play(id: song.id, title: song.title, artist: song.artist ?? "Unbekannt", cover: song.coverArt, date: .now, seconds: song.duration ?? 0))
        // shortcut: ganze Datei pro Eintrag, daher begrenzt; für längere Verläufe SQLite nehmen
        if plays.count > 20000 { plays.removeFirst(plays.count - 20000) }
        Folder.save(plays, "history.json")
        guard UserDefaults.standard.bool(forKey: "scrobble") else { return }
        reports.append(Report(id: song.id, time: Int(Date.now.timeIntervalSince1970 * 1000)))
        Folder.save(reports, "scrobbles.json")
        flush()
    }

    /// Meldet offene Wiedergaben, sobald der Server erreichbar ist.
    func flush() {
        guard !sending, !reports.isEmpty, Store.shared.api != nil, !Store.shared.isOffline else { return }
        sending = true
        Task {
            defer { sending = false }
            while let report = reports.first {
                do {
                    try await Store.shared.call("scrobble", [("id", report.id), ("time", "\(report.time)"), ("submission", "true")])
                } catch APIError.server {
                    // Titel gibt es nicht mehr: Meldung verwerfen.
                } catch { return }
                if !reports.isEmpty { reports.removeFirst() }
                Folder.save(reports, "scrobbles.json")
            }
        }
    }

    func clear() {
        plays = []
        Folder.save(plays, "history.json")
    }
    func clearReports() {
        reports = []
        Folder.save(reports, "scrobbles.json")
    }

    nonisolated static func top(_ keys: [String], _ count: Int = 10) -> [(key: String, count: Int)] {
        Dictionary(grouping: keys, by: \.self).map { (key: $0.key, count: $0.value.count) }
            .sorted { ($1.count, $0.key) < ($0.count, $1.key) }.prefix(count).map { $0 }
    }
}

struct StatsView: View {
    @State private var history = History.shared
    @State private var days = 30
    @State private var confirm = false

    var body: some View {
        let start = days == 0 ? Date.distantPast : Calendar.current.startOfDay(for: .now.addingTimeInterval(-Double(days - 1) * 86400))
        let plays = history.plays.filter { $0.date >= start }
        List {
            Picker("Zeitraum", selection: $days) { Text("7 Tage").tag(7); Text("30 Tage").tag(30); Text("Jahr").tag(365); Text("Alles").tag(0) }
                .pickerStyle(.segmented).listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            if !plays.isEmpty {
                Section {
                    LabeledContent("Wiedergaben", value: plays.count.formatted())
                    LabeledContent("Hörzeit", value: Duration.seconds(plays.reduce(0) { $0 + $1.seconds }).formatted(.units(allowed: [.hours, .minutes], width: .wide)))
                    LabeledContent("Verschiedene Titel", value: Set(plays.map(\.id)).count.formatted())
                }
                Section("Wann du hörst") {
                    let hours = Dictionary(grouping: plays) { Calendar.current.component(.hour, from: $0.date) }
                    Chart(0..<24, id: \.self) { h in BarMark(x: .value("Uhrzeit", h), y: .value("Wiedergaben", hours[h]?.count ?? 0)).foregroundStyle(.tint) }
                        .chartXScale(domain: -1...24)
                        .chartXAxis { AxisMarks(values: [0, 6, 12, 18]) { v in AxisGridLine(); AxisValueLabel("\(v.as(Int.self) ?? 0) Uhr") } }
                        .frame(height: 150).padding(.vertical, 6)
                }
                Section("Top-Interpreten") {
                    ForEach(History.top(plays.map(\.artist)), id: \.key) { LabeledContent($0.key, value: "\($0.count)×") }
                }
                Section("Top-Titel") {
                    ForEach(History.top(plays.map(\.id)), id: \.key) { hit in
                        if let play = plays.last(where: { $0.id == hit.key }) {
                            HStack(spacing: 12) {
                                Cover(id: play.cover, radius: 6).frame(width: 40)
                                VStack(alignment: .leading) { Text(play.title); Text(play.artist).font(.caption).foregroundStyle(.secondary) }.lineLimit(1)
                                Spacer()
                                Text("\(hit.count)×").foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .overlay { if plays.isEmpty { ContentUnavailableView("Noch nichts gehört", systemImage: "chart.bar", description: Text("Titel zählen, sobald die Hälfte gespielt wurde.")) } }
        .navigationTitle("Hörstatistik").navigationBarTitleDisplayMode(.inline)
        .toolbar { GlassButton { confirm = true } label: { RoundIcon("Verlauf löschen", "trash") }.tint(.primary).disabled(history.plays.isEmpty) }
        .glassAlert("Hörverlauf löschen?", isPresented: $confirm) {
            Button("Löschen", role: .destructive) { history.clear() }
            Button("Abbrechen", role: .cancel) {}
        } message: { Text("Die Statistik auf diesem Gerät beginnt neu. Der Server ist nicht betroffen.") }
    }
}
