import LilacCore
import SwiftUI
import WidgetKit

struct NextUpEntry: TimelineEntry {
    var date: Date
    var text: NextUpText?
}

struct NextUpProvider: TimelineProvider {
    func placeholder(in context: Context) -> NextUpEntry {
        let day = SampleWeek.usualWeek.makeDay(DayKey(.now))
        return NextUpEntry(date: .now, text: NextUpText(.meal(.lunch), day: day, schedule: Schedule()))
    }

    func getSnapshot(in context: Context, completion: @escaping (NextUpEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entry(at: .now, WidgetSnapshot.load()))
    }

    /// One entry per moment the answer can change, so the widget is right without the app running.
    func getTimeline(in context: Context, completion: @escaping (Timeline<NextUpEntry>) -> Void) {
        let snapshot = WidgetSnapshot.load()
        let moments = (snapshot?.days ?? []).flatMap { c in ([0] + NextUpEngine.changePoints(c)).map { c.today.day.date(minute: $0) } }
        let dates = [Date.now] + moments.filter { $0 > .now }.sorted()
        completion(Timeline(entries: dates.map { entry(at: $0, snapshot) }, policy: .atEnd))
    }

    private func entry(at date: Date, _ snapshot: WidgetSnapshot?) -> NextUpEntry {
        guard let c = snapshot?.days.first(where: { $0.today.day == DayKey(date) }) else { return NextUpEntry(date: date) }
        return NextUpEntry(date: date, text: NextUpText(NextUpEngine.next(c, minute: date.minuteOfDay()), day: c.today, schedule: c.schedule))
    }
}

struct NextUpWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: NextUpEntry

    private var text: NextUpText { entry.text ?? NextUpText.closed }

    var body: some View {
        switch family {
        case .accessoryInline: Label(text.title, systemImage: text.symbol)
        case .accessoryRectangular:
            VStack(alignment: .leading) {
                Label(text.title, systemImage: text.symbol).font(.headline).lineLimit(1)
                Text(text.detail).font(.caption).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: text.symbol).font(.title2).foregroundStyle(Color.lavender)
                Spacer(minLength: 0)
                Text(text.title).font(.headline).fontDesign(.rounded).foregroundStyle(Color.ink).lineLimit(2)
                Text(text.detail).font(.footnote).foregroundStyle(Color.muted).lineLimit(family == .systemSmall ? 3 : 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

extension NextUpText {
    static var closed: NextUpText {
        var t = NextUpText(.emptyPlan, day: DayRecord(day: DayKey(.now), meals: [], activities: []), schedule: Schedule())
        (t.title, t.detail) = ("Open Lilac", "Your plan needs a refresh.")
        return t
    }
}

@main
struct NextUpWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSnapshot.kind, provider: NextUpProvider()) { entry in
            NextUpWidgetView(entry: entry).containerBackground(Color.lavenderSoft, for: .widget).widgetURL(URL(string: "lilac://today"))
        }
        .configurationDisplayName("Next up")
        .description("The one thing to do next.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}
