import SwiftUI

struct ActivityRow: View {
    var e: ActivityEvent
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(color)
                .frame(width: 22, height: 22).background(Circle().fill(color.opacity(0.14)))
            VStack(alignment: .leading, spacing: 1) {
                Text(e.title).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                Text(e.detail).font(.system(size: 11)).foregroundStyle(Theme.ink3).lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(when(e.at)).font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.ink3)
        }
    }
    var icon: String {
        switch e.kind {
        case .deploy: "arrow.up.circle"
        case .started, .up, .siteUp: "play.fill"
        case .stopped: "stop.fill"
        case .restarting: "arrow.triangle.2.circlepath"
        case .down, .siteDown: "exclamationmark"
        case .action: "wrench.and.screwdriver"
        }
    }
    var color: Color {
        switch e.kind {
        case .deploy: Theme.accent
        case .started, .up, .siteUp: Theme.ok
        case .stopped, .restarting: Theme.warn
        case .down, .siteDown: Theme.critical
        case .action: Theme.ink2
        }
    }
}

/// "14:32" today, "Tue 14:32" this week, "2 Dec" before.
func when(_ d: Date) -> String {
    let f = DateFormatter()
    let cal = Calendar.current
    if cal.isDateInToday(d) { f.dateFormat = "HH:mm" }
    else if let w = cal.date(byAdding: .day, value: -6, to: Date()), d > w { f.dateFormat = "EEE HH:mm" }
    else { f.dateFormat = "d MMM" }
    return f.string(from: d)
}

struct ActivityPanel: View {
    @ObservedObject var fleet = Fleet.shared
    @State private var all = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionTitle(text: "Activity")
                if fleet.activity.count > 7 { Button("All") { all = true }.buttonStyle(.plain).font(Theme.small).foregroundStyle(Theme.accent) }
            }
            Panel(padding: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    if fleet.activity.isEmpty { Text("Nothing yet").font(Theme.small).foregroundStyle(Theme.ink3) }
                    ForEach(fleet.activity.prefix(7)) { ActivityRow(e: $0) }
                }
            }
        }
        .sheet(isPresented: $all) { ActivityList(shown: $all) }
    }
}

struct ActivityList: View {
    @Binding var shown: Bool
    @ObservedObject var fleet = Fleet.shared
    @State private var filter = "All"
    var body: some View {
        let apps = ["All"] + Array(Set(fleet.activity.compactMap(\.app))).sorted()
        let items = fleet.activity.filter { filter == "All" || $0.app == filter }
        let days = Dictionary(grouping: items) { Calendar.current.startOfDay(for: $0.at) }.sorted { $0.key > $1.key }
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Activity").font(.system(size: 16, weight: .semibold))
                Spacer()
                Picker("", selection: $filter) { ForEach(apps, id: \.self) { Text($0) } }.frame(width: 160)
                Button("Done") { shown = false }.keyboardShortcut(.defaultAction)
            }
            .padding(16)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(days, id: \.key) { day, events in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(day.formatted(date: .complete, time: .omitted)).font(Theme.label).foregroundStyle(Theme.ink3)
                            ForEach(events) { ActivityRow(e: $0) }
                        }
                    }
                }
                .padding(16)
            }
        }
        .frame(width: 520, height: 560)
        .background(Theme.bg)
        .foregroundStyle(Theme.ink)
    }
}
