import WidgetKit
import SwiftUI

struct GaamtachiWidget: Widget {
    let kind: String = "GaamtachiWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: GaamtachiWidgetProvider()) { entry in
            GaamtachiWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Gaâmtachi Pet")
        .description("Your companion pet says hi.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct GaamtachiWidgetView: View {
    let entry: WidgetEntry

    private var imageName: String {
        "widget_pet_\(entry.data.species)_\(entry.data.mood)"
    }

    private var phrase: String {
        let phrases = [
            "Your pet says hi",
            "Feed your pet",
            "Check in with your pet"
        ]
        let id = max(0, min(entry.data.phraseId, phrases.count - 1))
        return phrases[id]
    }

    var body: some View {
        VStack(spacing: 8) {
            Image(imageName)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: 80, maxHeight: 80)
            Text(phrase)
                .font(.caption)
                .foregroundColor(.primary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(hex: "DDEFE9"))
        .clipShape(RoundedRectangle(cornerRadius: 22))
    }
}

extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let r, g, b: UInt64
        switch hex.count {
        case 3:
            r = (int >> 8) & 0xF
            g = (int >> 4) & 0xF
            b = int & 0xF
            self.init(
                red: Double(r) / 15.0,
                green: Double(g) / 15.0,
                blue: Double(b) / 15.0
            )
        case 6:
            r = (int >> 16) & 0xFF
            g = (int >> 8) & 0xFF
            b = int & 0xFF
            self.init(
                red: Double(r) / 255.0,
                green: Double(g) / 255.0,
                blue: Double(b) / 255.0
            )
        default:
            self.init(.gray)
        }
    }
}

#Preview {
    let data = WidgetData(species: "dog", mood: "happy", phraseId: 0)
    let entry = WidgetEntry(data: data, date: Date())
    GaamtachiWidgetView(entry: entry)
}
