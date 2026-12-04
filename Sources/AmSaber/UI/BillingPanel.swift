import SwiftUI

struct BillingPanel: View {
    @ObservedObject var fleet = Fleet.shared
    @ObservedObject var settings = Prefs.shared

    var body: some View {
        let b = fleet.billing
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(text: "AWS", trailing: settings.awsProfile)
            Panel {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("This month").font(Theme.label).foregroundStyle(Theme.ink3)
                        Text(money(b.monthToDate, b.currency)).font(.system(size: 30, weight: .semibold).monospacedDigit())
                        if let g = b.monthToDateGross, let c = b.creditsThisMonth, c > 0.004 {
                            Text("\(money(g, b.currency)) usage, \(money(c, b.currency)) in credits")
                                .font(Theme.small).foregroundStyle(Theme.ink2)
                        }
                    }
                    if let f = b.forecast {
                        row("Forecast", money(f, b.currency))
                    }
                    if let granted = settings.creditsGranted {
                        let used = b.creditsUsedTotal ?? 0
                        VStack(alignment: .leading, spacing: 6) {
                            row("Credits left", money(max(0, granted - used), b.currency))
                            BarGauge(label: "Credits used", fraction: granted > 0 ? used / granted : nil,
                                     detail: "\(money(used, b.currency)) of \(money(granted, b.currency))")
                            if let monthly = monthlyCreditBurn, monthly > 0.01 {
                                let months = (granted - used) / monthly
                                Text(months > 120 ? "Lasts years at this rate" : "About \(Int(months)) months left at this rate")
                                    .font(Theme.small).foregroundStyle(Theme.ink3)
                            }
                        }
                    } else {
                        Text("Set your credit amount in Settings to track the balance.")
                            .font(Theme.small).foregroundStyle(Theme.ink3)
                    }
                }
            }
            if !b.months.isEmpty {
                Panel {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Monthly usage").font(Theme.label).foregroundStyle(Theme.ink3)
                        MonthBars(months: b.months, currency: b.currency)
                    }
                }
            }
            if !b.byService.isEmpty {
                Panel {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("By service").font(Theme.label).foregroundStyle(Theme.ink3)
                        ForEach(b.byService.prefix(6), id: \.service) { s in row(s.service, money(s.amount, b.currency)) }
                    }
                }
            }
            if !b.budgets.isEmpty {
                Panel {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Budgets").font(Theme.label).foregroundStyle(Theme.ink3)
                        ForEach(b.budgets, id: \.name) { x in
                            BarGauge(label: x.name, fraction: x.limit > 0 ? x.actual / x.limit : nil,
                                     detail: "\(money(x.actual, b.currency)) of \(money(x.limit, b.currency))")
                        }
                    }
                }
            }
            if let e = fleet.awsError ?? b.error {
                Text(e).font(Theme.small).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text(b.fetchedAt.map { "Updated \(ago($0)), daily" } ?? "Not loaded")
                    .font(.system(size: 10.5)).foregroundStyle(Theme.ink3).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    var monthlyCreditBurn: Double? {
        let recent = fleet.billing.months.suffix(3).map { $0.gross - $0.net }
        guard !recent.isEmpty else { return nil }
        return recent.reduce(0, +) / Double(recent.count)
    }

    func row(_ l: String, _ v: String) -> some View {
        HStack {
            Text(l).font(Theme.small).foregroundStyle(Theme.ink2).lineLimit(1)
            Spacer()
            Text(v).font(.system(size: 12.5, weight: .medium).monospacedDigit())
        }
    }
}

struct MonthBars: View {
    var months: [Billing.MonthCost]
    var currency: String
    var body: some View {
        let maxV = max(months.map(\.gross).max() ?? 1, 0.01)
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(months, id: \.month) { m in
                VStack(spacing: 4) {
                    Text(m.gross >= 1 ? "\(Int(m.gross.rounded()))" : m.gross > 0.004 ? String(format: "%.2f", m.gross) : "0")
                        .font(.system(size: 9.5).monospacedDigit()).foregroundStyle(Theme.ink3)
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 2).fill(Theme.accent.opacity(0.35))
                            .frame(height: max(2, 70 * m.gross / maxV))
                        RoundedRectangle(cornerRadius: 2).fill(Theme.accent)
                            .frame(height: m.net > 0.004 ? max(2, 70 * m.net / maxV) : 0)
                    }
                    .frame(height: 70, alignment: .bottom)
                    Text(label(m.month)).font(.system(size: 9.5)).foregroundStyle(Theme.ink3)
                }
                .frame(maxWidth: .infinity)
                .help("\(label(m.month)): \(money(m.gross, currency)) usage, \(money(m.net, currency)) paid")
            }
        }
        HStack(spacing: 12) {
            HStack(spacing: 4) { RoundedRectangle(cornerRadius: 2).fill(Theme.accent).frame(width: 10, height: 8); Text("paid").font(.system(size: 10)).foregroundStyle(Theme.ink3) }
            HStack(spacing: 4) { RoundedRectangle(cornerRadius: 2).fill(Theme.accent.opacity(0.35)).frame(width: 10, height: 8); Text("credits").font(.system(size: 10)).foregroundStyle(Theme.ink3) }
        }
    }
    func label(_ ym: String) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM"
        guard let d = f.date(from: ym) else { return ym }
        let o = DateFormatter(); o.dateFormat = "MMM"
        return o.string(from: d)
    }
}
