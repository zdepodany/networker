import Charts
import NetworkerCore
import SwiftUI

struct InternetView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("internet.window") private var windowMinutes = 15

    private var monitor: InternetMonitor { model.monitor }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                statusHeader
                statsGrid
                latencyChart
                outagesSection
            }
            .padding(24)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
        .background(.background)
    }

    // MARK: - Hlavička

    private var statusHeader: some View {
        let status = monitor.status
        return HStack(spacing: 16) {
            ZStack {
                Circle().fill(status.color.opacity(0.15)).frame(width: 64, height: 64)
                Image(systemName: status.symbol)
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(status.color)
                    .symbolEffect(.pulse, isActive: status == .unknown)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(status.label).font(.title.weight(.semibold))
                HStack(spacing: 12) {
                    if let ip = monitor.publicIP {
                        Label("Veřejná IP \(ip)", systemImage: "globe").textSelection(.enabled)
                    }
                    if let update = monitor.lastUpdate {
                        Label("Měřeno \(update.formatted(date: .omitted, time: .standard))", systemImage: "clock")
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    // MARK: - Metriky

    private var statsGrid: some View {
        let internet = monitor.medianLatency(.cloudflare)
        let gateway = monitor.medianLatency(.gateway)
        let loss = monitor.packetLoss(.cloudflare)
        let jitter = monitor.jitter(.cloudflare)
        let todayOutages = monitor.outages.filter { Calendar.current.isDateInToday($0.start) }

        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 14)], spacing: 14) {
            StatCard(title: "Latence internetu", value: internet?.latencyText ?? "–", detail: "medián za 5 min · 1.1.1.1", symbol: "globe", tint: .blue)
            StatCard(title: "Latence routeru", value: gateway?.latencyText ?? "–", detail: model.network?.gateway?.description ?? "brána", symbol: "wifi.router", tint: .indigo)
            StatCard(title: "Ztrátovost", value: loss.map { String(format: "%.0f %%", $0 * 100) } ?? "–", detail: "paketů za 5 min", symbol: "drop.triangle", tint: (loss ?? 0) > 0.05 ? .orange : .green)
            StatCard(title: "Jitter", value: jitter?.latencyText ?? "–", detail: "kolísání latence", symbol: "waveform.path.ecg", tint: .pink)
            StatCard(title: "Výpadky dnes", value: "\(todayOutages.count)", detail: todayOutages.isEmpty ? "bez výpadku" : "celkem \(Duration.seconds(todayOutages.map(\.duration).reduce(0, +)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated)))", symbol: "bolt.horizontal", tint: todayOutages.isEmpty ? .green : .red)
        }
    }

    // MARK: - Graf

    private var latencyChart: some View {
        let cutoff = Date.now.addingTimeInterval(-Double(windowMinutes) * 60)
        let samples = monitor.samples.filter { $0.date >= cutoff }
        let losses = samples.filter { $0.milliseconds == nil && $0.target.isExternal }

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Latence v čase").font(.headline)
                Spacer()
                Picker("Okno", selection: $windowMinutes) {
                    Text("5 min").tag(5)
                    Text("15 min").tag(15)
                    Text("1 hod").tag(60)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }

            if samples.isEmpty {
                ContentUnavailableView("Sbírám data…", systemImage: "chart.xyaxis.line", description: Text("První měření se objeví během několika sekund."))
                    .frame(height: 260)
            } else {
                Chart {
                    ForEach(samples.filter { $0.milliseconds != nil }) { sample in
                        LineMark(
                            x: .value("Čas", sample.date),
                            y: .value("Latence", sample.milliseconds ?? 0)
                        )
                        .foregroundStyle(by: .value("Cíl", sample.target.label))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                    }
                    ForEach(losses) { sample in
                        RuleMark(x: .value("Ztráta", sample.date))
                            .foregroundStyle(.red.opacity(0.35))
                            .lineStyle(StrokeStyle(lineWidth: 2))
                    }
                }
                .chartForegroundStyleScale([
                    MonitorTarget.gateway.label: DeviceKind.router.color,
                    MonitorTarget.cloudflare.label: Color.orange,
                    MonitorTarget.google.label: Color.green,
                ])
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisGridLine()
                        AxisValueLabel { if let ms = value.as(Double.self) { Text("\(Int(ms)) ms") } }
                    }
                }
                .chartXScale(domain: cutoff...Date.now)
                .chartLegend(position: .bottom, alignment: .leading)
                .frame(height: 260)
            }
        }
        .padding(18)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator.opacity(0.5)))
    }

    // MARK: - Výpadky

    private var outagesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Výpadky").font(.headline)
            if monitor.outages.isEmpty {
                Label("Od spuštění aplikace žádný výpadek", systemImage: "checkmark.seal")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(monitor.outages.reversed()) { outage in
                    HStack {
                        Image(systemName: outage.end == nil ? "bolt.horizontal.fill" : "bolt.horizontal")
                            .foregroundStyle(.red)
                        Text(outage.start.formatted(date: .abbreviated, time: .standard))
                        Spacer()
                        Text(outage.end == nil ? "probíhá" : Duration.seconds(outage.duration).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated)))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .padding(10)
                    .background(.red.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }
}
