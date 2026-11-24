import WidgetKit
import SwiftUI

private let appGroup = "group.com.gaamtachi.gaamtachi"

private let keySchema = "widget_schema_version"
private let keySpecies = "widget_species"
private let keyMood = "widget_mood"
private let keyPhraseId = "widget_phrase_id"

struct WidgetData: Codable {
    let species: String
    let mood: String
    let phraseId: Int
}

struct GaamtachiWidgetProvider: TimelineProvider {
    private var defaults: UserDefaults? {
        UserDefaults(suiteName: appGroup)
    }

    func placeholder(in context: Context) -> WidgetEntry {
        WidgetEntry(data: WidgetData(species: "dog", mood: "happy", phraseId: 0), date: Date())
    }

    func getSnapshot(in context: Context, completion: @escaping (WidgetEntry) -> ()) {
        let data = loadData()
        completion(WidgetEntry(data: data, date: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WidgetEntry>) -> ()) {
        let data = loadData()
        let entry = WidgetEntry(data: data, date: Date())
        let next = Calendar.current.date(byAdding: .hour, value: 1, to: Date()) ?? Date()
        let timeline = Timeline(entries: [entry], policy: .after(next))
        completion(timeline)
    }

    private func loadData() -> WidgetData {
        guard let defaults = defaults,
              let schema = defaults.object(forKey: keySchema) as? Int,
              schema >= 1 else {
            // Widget disabled or no data — return fallback
            return WidgetData(species: "dog", mood: "happy", phraseId: 0)
        }

        let species = defaults.string(forKey: keySpecies) ?? "dog"
        let mood = defaults.string(forKey: keyMood) ?? "happy"
        let phraseId = defaults.integer(forKey: keyPhraseId)
        return WidgetData(species: species, mood: mood, phraseId: phraseId)
    }
}

struct WidgetEntry: TimelineEntry {
    let data: WidgetData
    let date: Date
}
