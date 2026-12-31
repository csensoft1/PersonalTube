import SwiftUI
import WidgetKit

struct ShortcutEntry: TimelineEntry {
    let date: Date
}

struct ShortcutProvider: TimelineProvider {
    func placeholder(in context: Context) -> ShortcutEntry { ShortcutEntry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (ShortcutEntry) -> Void) {
        completion(placeholder(in: context))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<ShortcutEntry>) -> Void) {
        completion(Timeline(entries: [placeholder(in: context)], policy: .never))
    }
}

struct TubeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PersonalTubeLibrary", provider: ShortcutProvider()) { _ in
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: "play.rectangle.fill").font(.largeTitle).foregroundStyle(.orange)
                Spacer()
                Text("ChannelNest").font(.caption.weight(.medium))
                Text("Watch Later").font(.headline)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .containerBackground(.fill.tertiary, for: .widget)
            .widgetURL(URL(string: "personaltube://library"))
        }
        .configurationDisplayName("Watch Later")
        .description("Open the current profile’s saved videos.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
