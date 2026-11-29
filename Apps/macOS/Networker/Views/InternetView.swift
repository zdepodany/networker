import Charts
import NetworkerCore
import SwiftUI

struct InternetView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("internet.window") private var windowMinutes = 15
    @State private var showAllOutages = false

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

    /// Okna nad 1 hodinu se kreslí z uložených 5minutových souhrnů.
    private var usesHistory: Bool { windowMinutes > 60 }

    private var latencyChart: some View {
        let cutoff = Date.now.addingTimeInterval(-Double(windowMinutes) * 60)
        let samples = usesHistory ? [] : monitor.samples.filter { $0.date >= cutoff }
        let losses = samples.filter { $0.milliseconds == nil && $0.target.isExternal }
        let buckets = usesHistory ? monitor.latencyHistory.filter { $0.start >= cutoff } : []
        let lossyBuckets = buckets.filter { $0.target.isExternal && $0.loss >= 0.1 }

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Latence v čase").font(.headline)
                Spacer()
                Picker("Okno", selection: $windowMinutes) {
                    Text("5 min").tag(5)
                    Text("15 min").tag(15)
                    Text("1 hod").tag(60)
                    Text("24 hod").tag(24 * 60)
                    Text("7 dní").tag(7 * 24 * 60)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }

            if usesHistory, buckets.isEmpty {
                ContentUnavailableView("Zatím bez historie", systemImage: "chart.xyaxis.line", description: Text("Souhrny latence se ukládají každých 5 minut."))
                    .frame(height: 260)
            } else if !usesHistory, samples.isEmpty {
                ContentUnavailableView("Sbírám data…", systemImage: "chart.xyaxis.line", description: Text("První měření se objeví během několika sekund."))
                    .frame(height: 260)
            } else {
                Chart {
                    ForEach(buckets.filter { $0.median != nil }, id: \.self) { bucket in
                        LineMark(
                            x: .value("Čas", bucket.start),
                            y: .value("Latence", bucket.median ?? 0)
                        )
                        .foregroundStyle(by: .value("Cíl", bucket.target.label))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                    }
                    ForEach(lossyBuckets, id: \.self) { bucket in
                        RuleMark(x: .value("Ztráta", bucket.start))
                            .foregroundStyle(.red.opacity(0.2 + 0.5 * bucket.loss))
                            .lineStyle(StrokeStyle(lineWidth: 2))
                    }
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
        let outages = Array(monitor.outages.reversed())
        let visible = showAllOutages ? outages : Array(outages.prefix(20))
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Výpadky").font(.headline)
                Spacer()
                if let url = monitor.historyURL {
                    Button("Zobrazit soubor s historií", systemImage: "doc.text.magnifyingglass") {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .help(url.path(percentEncoded: false))
                }
            }
            if outages.isEmpty {
                Label("Zatím žádný zaznamenaný výpadek", systemImage: "checkmark.seal")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(visible) { outage in
                    HStack {
                        Image(systemName: outage.end == nil ? "bolt.horizontal.fill" : "bolt.horizontal")
                            .foregroundStyle(outage.kind == .network ? .red : .orange)
                        Text(outage.start.formatted(date: .abbreviated, time: .standard))
                        Text(outage.kind.label)
                            .foregroundStyle(.secondary)
                        if let key = outage.networkKey, key != model.networkKey {
                            Text("· \(model.networkLabel(for: key))")
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(outage.end == nil ? "probíhá" : Duration.seconds(outage.duration).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated)))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .padding(10)
                    .background(.red.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                }
                if outages.count > visible.count || showAllOutages {
                    Button(showAllOutages ? "Zobrazit méně" : "Zobrazit všechny (\(outages.count))") {
                        showAllOutages.toggle()
                    }
                    .buttonStyle(.link)
                }
            }
        }
    }
}
