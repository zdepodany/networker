import Charts
import NetworkerCore
import SwiftUI

struct SpeedTestView: View {
    @Environment(AppModel.self) private var model

    @State private var filter: NetworkFilter = .current

    private var tester: SpeedTester { model.speedTester }

    /// Které sítě ukazuje historie.
    enum NetworkFilter: Hashable {
        case current
        case all
        case network(String?)
    }

    /// Měření v síti, ve které je Mac teď.
    private var currentNetworkHistory: [SpeedTestResult] {
        tester.history.filter { $0.networkKey == model.networkKey }
    }

    private var filteredHistory: [SpeedTestResult] {
        switch filter {
        case .current: currentNetworkHistory
        case .all: tester.history
        case let .network(key): tester.history.filter { $0.networkKey == key }
        }
    }

    /// Sítě z historie kromě aktuální.
    private var otherNetworkKeys: [String?] {
        tester.historyNetworkKeys.filter { $0 != model.networkKey }
    }

    /// Výsledek k zobrazení: probíhající test, jinak poslední dokončený v této síti.
    private var shown: SpeedTestResult? { tester.current ?? currentNetworkHistory.first }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                hero
                if let error = tester.lastError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                }
                statsGrid
                if !tester.throughput.isEmpty {
                    liveChart
                }
                if !otherNetworkKeys.isEmpty { networkFilterBar }
                if filteredHistory.count > 1 {
                    historyChart
                }
                historyList
            }
            .padding(24)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
        .background(.background)
        .onChange(of: tester.historyNetworkKeys) { _, keys in
            // Vybraná síť zmizela z historie (smazáno) → zpět na aktuální.
            if case let .network(key) = filter, !keys.contains(key) { filter = .current }
        }
    }

    // MARK: - Hlavní panel s budíkem

    private var hero: some View {
        HStack(alignment: .center, spacing: 32) {
            SpeedGauge(
                mbps: tester.currentMbps,
                progress: tester.progress,
                phase: tester.phase,
                isRunning: tester.isRunning
            )
            .frame(width: 220, height: 220)

            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 32) {
                    BigResult(title: "Stahování", symbol: "arrow.down.circle.fill", tint: .blue,
                              mbps: value(for: .download), isActive: tester.phase == .download)
                    BigResult(title: "Odesílání", symbol: "arrow.up.circle.fill", tint: .purple,
                              mbps: value(for: .upload), isActive: tester.phase == .upload)
                }

                HStack(spacing: 12) {
                    if tester.isRunning {
                        Button(role: .cancel) {
                            tester.cancel()
                        } label: {
                            Label("Zastavit", systemImage: "stop.fill")
                                .frame(minWidth: 110)
                        }
                        .controlSize(.large)
                    } else {
                        Button {
                            model.startSpeedTest()
                        } label: {
                            Label(currentNetworkHistory.isEmpty ? "Spustit test" : "Měřit znovu", systemImage: "play.fill")
                                .frame(minWidth: 110)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .keyboardShortcut(.return, modifiers: [.command])
                        .disabled(model.isDisconnected)
                    }
                    Text(caption)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(22)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.separator.opacity(0.5)))
    }

    /// Během testu ukazujeme u aktivní fáze živou hodnotu, jinak výsledek.
    private func value(for phase: SpeedTestPhase) -> Double? {
        if tester.isRunning {
            if tester.phase == phase { return tester.currentMbps }
            let result = phase == .download ? tester.current?.downloadMbps : tester.current?.uploadMbps
            return (result ?? 0) > 0 ? result : nil
        }
        return phase == .download ? shown?.downloadMbps : shown?.uploadMbps
    }

    private var caption: String {
        if let phase = tester.phase {
            return "Měřím – \(phase.label.lowercased())…"
        }
        if let last = currentNetworkHistory.first {
            var parts = ["Měřeno \(last.date.formatted(.relative(presentation: .named)))"]
            if let server = last.server { parts.append("server Cloudflare \(server)") }
            return parts.joined(separator: " · ")
        }
        return "Test trvá asi 25 s a přenese desítky až stovky MB dat."
    }

    // MARK: - Metriky

    private var statsGrid: some View {
        let result = shown
        let grade = result?.bufferbloatGrade
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 14)], spacing: 14) {
            StatCard(title: "Latence v klidu", value: result?.idleLatencyMs?.latencyText ?? "–",
                     detail: "medián · 1.1.1.1", symbol: "timer", tint: .teal)
            StatCard(title: "Jitter", value: result?.idleJitterMs?.latencyText ?? "–",
                     detail: "kolísání latence", symbol: "waveform.path.ecg", tint: .pink)
            StatCard(title: "Latence při stahování", value: result?.downloadLatencyMs?.latencyText ?? "–",
                     detail: increaseText(result?.downloadLatencyMs, idle: result?.idleLatencyMs), symbol: "arrow.down.to.line", tint: .blue)
            StatCard(title: "Latence při odesílání", value: result?.uploadLatencyMs?.latencyText ?? "–",
                     detail: increaseText(result?.uploadLatencyMs, idle: result?.idleLatencyMs), symbol: "arrow.up.to.line", tint: .purple)
            StatCard(title: "Bufferbloat", value: grade ?? "–",
                     detail: grade.map(gradeDescription) ?? "nárůst latence pod zátěží", symbol: "gauge.with.dots.needle.33percent", tint: gradeColor(grade))
        }
    }

    private func increaseText(_ loaded: Double?, idle: Double?) -> String {
        guard let loaded, let idle else { return "pod zátěží" }
        return "+\(max(0, loaded - idle).latencyText) oproti klidu"
    }

    private func gradeDescription(_ grade: String) -> String {
        switch grade {
        case "A+", "A": "výborné – hovory i hry bez zádrhelů"
        case "B": "dobré"
        case "C": "znatelné zpoždění při zátěži"
        default: "videohovory a hry budou trpět"
        }
    }

    private func gradeColor(_ grade: String?) -> Color {
        switch grade {
        case "A+", "A": .green
        case "B": .yellow
        case "C": .orange
        case nil: .secondary
        default: .red
        }
    }

    // MARK: - Živý graf

    private var liveChart: some View {
        Card(title: "Průběh testu") {
            Chart(tester.throughput) { sample in
                AreaMark(
                    x: .value("Čas", sample.elapsed),
                    y: .value("Rychlost", sample.mbps),
                    series: .value("Fáze", sample.phase.label)
                )
                .foregroundStyle(by: .value("Fáze", sample.phase.label))
                .interpolationMethod(.monotone)
                .opacity(0.25)
                LineMark(
                    x: .value("Čas", sample.elapsed),
                    y: .value("Rychlost", sample.mbps),
                    series: .value("Fáze", sample.phase.label)
                )
                .foregroundStyle(by: .value("Fáze", sample.phase.label))
                .interpolationMethod(.monotone)
                .lineStyle(StrokeStyle(lineWidth: 2))
            }
            .chartForegroundStyleScale([
                SpeedTestPhase.download.label: Color.blue,
                SpeedTestPhase.upload.label: Color.purple,
            ])
            .chartXScale(domain: 0...model.speedTester.configuration.transferDuration)
            .chartXAxis {
                AxisMarks { value in
                    AxisGridLine()
                    AxisValueLabel { if let s = value.as(Double.self) { Text("\(Int(s)) s") } }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine()
                    AxisValueLabel { if let v = value.as(Double.self) { Text("\(Int(v))") } }
                }
            }
            .chartYAxisLabel("Mb/s")
            .chartLegend(position: .bottom, alignment: .leading)
            .frame(height: 200)
        }
    }

    // MARK: - Historie

    private var networkFilterBar: some View {
        HStack {
            Text("Historie").font(.title3.weight(.semibold))
            Spacer()
            Picker("Síť", selection: $filter) {
                Text("Tato síť – \(model.networkLabel(for: model.networkKey))").tag(NetworkFilter.current)
                Divider()
                ForEach(otherNetworkKeys, id: \.self) { key in
                    Text(model.networkLabel(for: key)).tag(NetworkFilter.network(key))
                }
                Divider()
                Text("Všechny sítě").tag(NetworkFilter.all)
            }
            .pickerStyle(.menu)
            .fixedSize()
        }
    }

    private var historyChart: some View {
        let results = filteredHistory.reversed()
        return Card(title: "Historie rychlosti") {
            Chart {
                ForEach(results) { result in
                    LineMark(x: .value("Datum", result.date), y: .value("Mb/s", result.downloadMbps), series: .value("Směr", "Stahování"))
                        .foregroundStyle(by: .value("Směr", "Stahování"))
                    PointMark(x: .value("Datum", result.date), y: .value("Mb/s", result.downloadMbps))
                        .foregroundStyle(by: .value("Směr", "Stahování"))
                        .symbolSize(30)
                    LineMark(x: .value("Datum", result.date), y: .value("Mb/s", result.uploadMbps), series: .value("Směr", "Odesílání"))
                        .foregroundStyle(by: .value("Směr", "Odesílání"))
                    PointMark(x: .value("Datum", result.date), y: .value("Mb/s", result.uploadMbps))
                        .foregroundStyle(by: .value("Směr", "Odesílání"))
                        .symbolSize(30)
                }
            }
            .chartForegroundStyleScale(["Stahování": Color.blue, "Odesílání": Color.purple])
            .chartYAxisLabel("Mb/s")
            .chartLegend(position: .bottom, alignment: .leading)
            .frame(height: 200)
        }
    }

    private var historyList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Předchozí měření").font(.headline)
                Spacer()
                if !filteredHistory.isEmpty {
                    Menu {
                        if filter == .all {
                            Button("Smazat celou historii", role: .destructive) { tester.clearHistory() }
                        } else {
                            Button("Smazat měření této sítě", role: .destructive) {
                                tester.deleteResults(Set(filteredHistory.map(\.id)))
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .disabled(tester.isRunning)
                }
            }
            if filteredHistory.isEmpty {
                Label(tester.history.isEmpty ? "Zatím žádné měření" : "V této síti zatím žádné měření", systemImage: "speedometer")
                    .foregroundStyle(.secondary)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 0) {
                    GridRow {
                        Text("Datum")
                        Text("Stahování").gridColumnAlignment(.trailing)
                        Text("Odesílání").gridColumnAlignment(.trailing)
                        Text("Latence").gridColumnAlignment(.trailing)
                        Text("Bufferbloat").gridColumnAlignment(.center)
                        Text("Server")
                        if filter == .all { Text("Síť") }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 6)
                    ForEach(filteredHistory) { result in
                        Divider()
                        GridRow {
                            Text(result.date.formatted(date: .abbreviated, time: .shortened))
                            Text(result.downloadMbps.mbpsText).foregroundStyle(.blue)
                            Text(result.uploadMbps.mbpsText).foregroundStyle(.purple)
                            Text(result.idleLatencyMs?.latencyText ?? "–")
                            Text(result.bufferbloatGrade ?? "–")
                                .fontWeight(.semibold)
                                .foregroundStyle(gradeColor(result.bufferbloatGrade))
                            Text(result.server ?? "–").foregroundStyle(.secondary)
                            if filter == .all {
                                Text(model.networkLabel(for: result.networkKey)).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .monospacedDigit()
                        .padding(.vertical, 7)
                        .contextMenu {
                            Button("Smazat měření", role: .destructive) { tester.deleteResult(result.id) }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Komponenty

private struct Card<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            content
        }
        .padding(18)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator.opacity(0.5)))
    }
}

private struct BigResult: View {
    let title: String
    let symbol: String
    let tint: Color
    let mbps: Double?
    let isActive: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: symbol)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .labelStyle(TintedIconLabelStyle(tint: tint))
                .symbolEffect(.pulse, isActive: isActive)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(mbps?.mbpsText ?? "–")
                    .font(.system(size: 40, weight: .semibold, design: .rounded))
                    .contentTransition(.numericText())
                    .monospacedDigit()
                Text("Mb/s").font(.callout).foregroundStyle(.secondary)
            }
        }
        .animation(.default, value: mbps)
    }
}

/// Kruhový budík s logaritmickou stupnicí 0–1000 Mb/s a prstencem průběhu testu.
private struct SpeedGauge: View {
    let mbps: Double?
    let progress: Double
    let phase: SpeedTestPhase?
    let isRunning: Bool

    private static let ticks: [Double] = [0, 5, 10, 50, 100, 250, 500, 1000]
    private let sweep = 0.75  // 270°

    /// 0…1 na logaritmické stupnici.
    private func fraction(_ value: Double) -> Double {
        min(1, log10(1 + max(0, value)) / log10(1001))
    }

    private var tint: Color { phase == .upload ? .purple : .blue }

    var body: some View {
        GeometryReader { geometry in
            let size = min(geometry.size.width, geometry.size.height)
            let lineWidth = size * 0.07
            ZStack {
                // Stupnice
                Circle()
                    .trim(from: 0, to: sweep)
                    .stroke(.quaternary, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(135))
                Circle()
                    .trim(from: 0, to: sweep * fraction(mbps ?? 0))
                    .stroke(
                        AngularGradient(colors: [tint.opacity(0.5), tint], center: .center, startAngle: .degrees(0), endAngle: .degrees(270)),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                    )
                    .rotationEffect(.degrees(135))
                    .animation(.easeOut(duration: 0.25), value: mbps)

                // Popisky stupnice
                ForEach(Self.ticks, id: \.self) { tick in
                    let angle = Angle.degrees(135 + 270 * fraction(tick))
                    let radius = size / 2 - lineWidth * 2.1
                    Text(tick >= 1000 ? "1G" : "\(Int(tick))")
                        .font(.system(size: size * 0.05, weight: .medium))
                        .foregroundStyle(.secondary)
                        .position(x: size / 2 + radius * cos(angle.radians), y: size / 2 + radius * sin(angle.radians))
                }

                // Průběh testu
                if isRunning {
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(tint.opacity(0.6), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(-lineWidth * 0.9)
                        .animation(.linear(duration: 0.2), value: progress)
                }

                VStack(spacing: 2) {
                    if let phase {
                        Text(phase.label)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(tint)
                    }
                    Text(mbps?.mbpsText ?? (isRunning ? "…" : "–"))
                        .font(.system(size: size * 0.19, weight: .bold, design: .rounded))
                        .contentTransition(.numericText())
                        .monospacedDigit()
                    Text("Mb/s").font(.caption).foregroundStyle(.secondary)
                }
                .offset(y: size * 0.03)
            }
            .frame(width: size, height: size)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

extension Double {
    /// Rychlost v Mb/s – pod 10 s jedním desetinným místem.
    var mbpsText: String {
        self < 10 ? String(format: "%.1f", self) : String(format: "%.0f", self)
    }
}
