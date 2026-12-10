import SwiftUI
import DeviceActivity
import ManagedSettings
import FamilyControls

@main struct LockedInReport: DeviceActivityReportExtension {
    var body: some DeviceActivityReportScene { TodayReport { TodayReportView(configuration: $0) } }
}

struct TodayReport: DeviceActivityReportScene {
    let context: DeviceActivityReport.Context = .lockedInToday
    let content: (TodayConfiguration) -> TodayReportView

    func makeConfiguration(representing data: DeviceActivityResults<DeviceActivityData>) async -> TodayConfiguration {
        var applications: [ApplicationToken: TimeInterval] = [:]
        var websites: [WebDomainToken: TimeInterval] = [:]
        var updated: Date?
        // All aggregation stays in this extension's memory; no app group or persistence.
        for await device in data {
            updated = max(updated ?? .distantPast, device.lastUpdatedDate)
            for await segment in device.activitySegments {
                for await category in segment.categories {
                    for await app in category.applications {
                        if let token = app.application.token, app.totalActivityDuration.isFinite {
                            applications[token, default: 0] += max(0, app.totalActivityDuration)
                        }
                    }
                    for await website in category.webDomains {
                        if let token = website.webDomain.token, website.totalActivityDuration.isFinite {
                            websites[token, default: 0] += max(0, website.totalActivityDuration)
                        }
                    }
                }
            }
        }
        return TodayConfiguration(apps: applications.sorted { $0.value > $1.value }.prefix(10).map { AppUsage(token: $0.key, seconds: $0.value) },
            websites: websites.sorted { $0.value > $1.value }.prefix(5).map { WebsiteUsage(token: $0.key, seconds: $0.value) },
            updatedAt: updated)
    }
}

struct AppUsage: Identifiable { var token: ApplicationToken; var seconds: TimeInterval; var id: ApplicationToken { token } }
struct WebsiteUsage: Identifiable { var token: WebDomainToken; var seconds: TimeInterval; var id: WebDomainToken { token } }
struct TodayConfiguration { var apps: [AppUsage]; var websites: [WebsiteUsage]; var updatedAt: Date? }

struct TodayReportView: View {
    var configuration: TodayConfiguration
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 16) {
            if configuration.apps.isEmpty && configuration.websites.isEmpty {
                ContentUnavailableView("No usage returned", systemImage: "chart.bar", description: Text("Apple has not returned activity for these choices today. This does not confirm zero usage."))
            } else {
                Text("Most used from your choices").font(.headline)
                ForEach(configuration.apps) { app in
                    HStack {
                        Label(app.token).labelStyle(.titleAndIcon)
                        Spacer()
                        Text(duration(app.seconds)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    Divider()
                }
                if !configuration.websites.isEmpty {
                    Text("Websites").font(.headline)
                    ForEach(configuration.websites) { website in
                        HStack {
                            Label(website.token).labelStyle(.titleAndIcon)
                            Spacer()
                            Text(duration(website.seconds)).monospacedDigit().foregroundStyle(.secondary)
                        }
                        Divider()
                    }
                }
                Text("Up to 10 apps and 5 websites. App and website time can overlap; they are not added into one total.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let date = configuration.updatedAt {
                Text("Apple last updated: \(date.formatted(date: .abbreviated, time: .shortened))")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
        }
    }
    private func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int(min(seconds, 31_536_000) / 60)
        if minutes == 0 { return seconds > 0 ? "<1 min" : "0 min" }
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes) min"
    }
}
