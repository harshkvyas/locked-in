import SwiftUI
import WidgetKit

struct QuickAccessEntry: TimelineEntry { let date: Date }
struct QuickAccessProvider: TimelineProvider {
    func placeholder(in context: Context) -> QuickAccessEntry { QuickAccessEntry(date: Date()) }
    func getSnapshot(in context: Context, completion: @escaping (QuickAccessEntry) -> Void) { completion(QuickAccessEntry(date: Date())) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<QuickAccessEntry>) -> Void) {
        completion(Timeline(entries: [QuickAccessEntry(date: Date())], policy: .never))
    }
}

struct QuickAccessWidgetView: View {
    @Environment(\.widgetFamily) private var family
    private let green = Color(red: 0.20, green: 0.36, blue: 0.23)
    var entry: QuickAccessEntry
    var body: some View {
        Group {
            switch family {
            case .accessoryInline:
                Label("One small start", systemImage: "scope")
            case .accessoryCircular:
                Image(systemName: "scope").font(.title).accessibilityLabel("Open focus")
            case .accessoryRectangular:
                VStack(alignment: .leading) {
                    Label("LOCKED IN", systemImage: "scope").font(.headline)
                    Text("One small start").font(.caption)
                }.accessibilityLabel("Open focus. One small start.")
            case .systemMedium:
                VStack(alignment: .leading, spacing: 12) {
                    HStack { Text("LOCKED IN").font(.caption.weight(.semibold)); Spacer(); Text("At your pace").font(.caption).foregroundStyle(.secondary) }
                    HStack(spacing: 10) {
                        shortcut("Focus", symbol: "scope", action: .focus)
                        shortcut("Add a task", symbol: "plus", action: .capture)
                        shortcut("Check in", symbol: "heart", action: .feeling)
                    }
                }
            default:
                VStack(alignment: .leading, spacing: 10) {
                    Image(systemName: "scope").font(.title2).foregroundStyle(green)
                    Text("One small\nstart.").font(.system(.title3, design: .rounded, weight: .bold))
                    Text("Open focus").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).accessibilityLabel("Open focus. One small start.")
            }
        }
        .widgetURL(QuickAction.focus.url)
        .containerBackground(for: .widget) { Color(.systemBackground) }
    }
    private func shortcut(_ title: String, symbol: String, action: QuickAction) -> some View {
        Link(destination: action.url) {
            VStack(spacing: 8) {
                Image(systemName: symbol).font(.title3)
                Text(title).font(.caption.weight(.medium))
            }.frame(maxWidth: .infinity, minHeight: 72)
                .foregroundStyle(green)
                .background(green.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
        }.accessibilityLabel(title == "Check in" ? "Open feeling check-in" : title)
    }
}

@main struct LockedInQuickAccessWidget: Widget {
    let kind = "LockedInQuickAccess"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: QuickAccessProvider()) { QuickAccessWidgetView(entry: $0) }
            .configurationDisplayName("One small start")
            .description("Open focus, add a task, or check in. Your private entries never appear here.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryInline, .accessoryCircular, .accessoryRectangular])
    }
}
