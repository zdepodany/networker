import NetworkerCore
import SwiftUI

/// Radiální mapa sítě ve vrstvách: router uprostřed, kolem něj síťové prvky (AP, switche, extendery)
/// a na vnějším okruhu koncová zařízení. Zařízení, u kterých víme, přes který prvek jsou připojená
/// (klienti extenderu), visí na něm; ostatní vedou rovnou k routeru.
struct TopologyView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.modelContext) private var context
    let devices: [Device]
    @Binding var selection: Device.ID?

    @State private var hovered: Device.ID?
    /// Právě přetahované zařízení – výchozí bod a posun kurzoru.
    @State private var drag: DragState?
    @AppStorage("map.showOffline") private var showOffline = true

    private var router: Device? { devices.first { $0.isGateway } }

    private var others: [Device] {
        devices
            .filter { !$0.isGateway && (showOffline || $0.isOnline) }
            .sorted { lhs, rhs in
                if lhs.kind.sortOrder != rhs.kind.sortOrder { return lhs.kind.sortOrder < rhs.kind.sortOrder }
                return lhs.ipSortKey < rhs.ipSortKey
            }
    }

    /// Rodič zařízení na mapě (ID prvku, přes který je připojené). Chybí = router.
    private func parents(of nodes: [Device]) -> [Device.ID: Device.ID] {
        var extenderByMAC: [String: Device.ID] = [:]
        for device in nodes where device.kind == .extender && !device.isBehindExtender {
            if let mac = device.macAddress { extenderByMAC[mac] = device.id }
        }
        var result: [Device.ID: Device.ID] = [:]
        for device in nodes where device.isBehindExtender {
            if let mac = device.macAddress, let parent = extenderByMAC[mac] { result[device.id] = parent }
        }
        // Thread zařízení visí na border routeru své sítě (nebo na prvním, pokud síť neznáme).
        let borderRouters = nodes.filter { $0.threadNetworkName != nil && !$0.isMatterNode && $0.isOnline }
            + nodes.filter { $0.threadNetworkName != nil && !$0.isMatterNode && !$0.isOnline }
        for device in nodes where device.isThread {
            let router = borderRouters.first { $0.threadNetworkName == device.threadNetworkName } ?? borderRouters.first
            // Rozbočovač musí ležet ve vnitřní vrstvě – border router za extenderem by nešlo vykreslit.
            if let router, result[router.id] == nil { result[device.id] = router.id }
        }
        // Tento Mac visí na access pointu, ke kterému je připojený přes Wi-Fi.
        if let apID = model.connectedAPDeviceID,
           let ap = nodes.first(where: { $0.id == apID }), !ap.isGateway,
           let me = nodes.first(where: \.isThisDevice) {
            result[me.id] = apID
        }
        return result
    }

    var body: some View {
        if devices.isEmpty {
            emptyState
        } else {
            GeometryReader { geometry in
                let nodes = others
                let layout = TopologyLayout(
                    size: geometry.size, devices: nodes, parents: parents(of: nodes),
                    dragged: drag.map { [$0.id: $0.position(in: geometry.size)] } ?? [:]
                )
                ZStack {
                    RadarBackground(center: layout.center, radius: layout.outerRadius)

                    TimelineView(.animation(minimumInterval: 1 / 30)) { timeline in
                        ConnectionsCanvas(
                            layout: layout,
                            devices: nodes,
                            highlighted: hovered ?? selection,
                            time: timeline.date.timeIntervalSinceReferenceDate
                        )
                    }

                    ForEach(nodes) { device in
                        let point = layout.position(of: device.id)
                        TopologyNode(
                            device: device,
                            isSelected: selection == device.id,
                            isHovered: hovered == device.id,
                            // Popisek dáme na vnější stranu, aby ho nekřížila spojnice z routeru.
                            labelAbove: point.y < layout.center.y - 1
                        )
                        // Gesta musí být PŘED .position – ten roztáhne pohled přes celou mapu
                        // a hover/tap by pak reagoval kdekoli.
                        .onHover { inside in
                            withAnimation(.snappy(duration: 0.15)) { hovered = inside ? device.id : (hovered == device.id ? nil : hovered) }
                        }
                        .onTapGesture { selection = device.id }
                        .gesture(dragGesture(for: device, layout: layout, size: geometry.size))
                        .contextMenu {
                            if device.mapOffset != nil {
                                Button("Vrátit na automatické místo", systemImage: "arrow.uturn.backward") {
                                    withAnimation(.spring(duration: 0.5)) { device.mapOffset = nil }
                                    try? context.save()
                                }
                            }
                        }
                        .position(point)
                    }

                    RouterNode(router: router, isSelected: selection == router?.id)
                        .onTapGesture { selection = router?.id }
                        .position(layout.center)
                }
                .animation(.spring(duration: 0.6, bounce: 0.2), value: nodes.map(\.id))
                .contentShape(Rectangle())
                // Tah se měří vůči celé mapě – lokální souřadnice uzlu se během tažení posouvají s ním.
                .coordinateSpace(.named(Self.mapSpace))
                .onTapGesture { selection = nil }
            }
            .overlay(alignment: .bottomLeading) { Legend(devices: others) }
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 8) {
                    if devices.contains(where: { $0.mapOffset != nil }) {
                        Button("Obnovit rozložení", systemImage: "circle.grid.cross") { resetLayout() }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(.regularMaterial, in: Capsule())
                            .help("Vrátit všechna ručně přesunutá zařízení na automatická místa")
                    }
                    Toggle("Zobrazit offline", isOn: $showOffline)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .padding(10)
                        .background(.regularMaterial, in: Capsule())
                }
                .padding(14)
            }
            .background(.background)
        }
    }

    // MARK: - Ruční rozmístění

    private static let mapSpace = "topologyMap"

    private func dragGesture(for device: Device, layout: TopologyLayout, size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.mapSpace))
            .onChanged { value in
                withoutAnimation {
                    if drag?.id != device.id {
                        drag = DragState(id: device.id, origin: layout.position(of: device.id), translation: .zero)
                    }
                    drag?.translation = value.translation
                }
            }
            .onEnded { value in
                guard var final = drag, final.id == device.id else { return }
                final.translation = value.translation
                let point = final.position(in: size)
                // Uložení i konec tahu v jedné transakci bez animace – uzel zůstane přesně tam, kde se pustil.
                withoutAnimation {
                    device.mapOffset = CGPoint(
                        x: (point.x - layout.center.x) / layout.outerRadius,
                        y: (point.y - layout.center.y) / layout.outerRadius
                    )
                    drag = nil
                }
                try? context.save()
            }
    }

    private func withoutAnimation(_ body: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, body)
    }

    private func resetLayout() {
        withAnimation(.spring(duration: 0.6, bounce: 0.2)) {
            for device in devices where device.mapOffset != nil { device.mapOffset = nil }
        }
        try? context.save()
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(model.isScanning ? "Prohledávám síť…" : "Zatím žádná zařízení", systemImage: "point.3.connected.trianglepath.dotted")
        } description: {
            if model.isAutoScanPaused {
                Text("Tahle síť není označená jako „Moje síť“, proto se neskenuje automaticky. Skenuj jen sítě, ve kterých na to máš svolení.")
            } else {
                Text("Networker projde celou lokální síť a zobrazí všechno, co v ní najde.")
            }
        } actions: {
            if model.isScanning {
                ProgressView()
            } else {
                Button("Skenovat síť") { Task { await model.scan() } }
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}

// MARK: - Layout

private struct DragState {
    let id: Device.ID
    let origin: CGPoint
    var translation: CGSize

    /// Aktuální pozice uzlu, oříznutá na plochu mapy.
    func position(in size: CGSize) -> CGPoint {
        let margin = TopologyLayout.nodeSize / 2 + 4
        return CGPoint(
            x: min(max(origin.x + translation.width, margin), max(margin, size.width - margin)),
            y: min(max(origin.y + translation.height, margin), max(margin, size.height - margin))
        )
    }
}

struct TopologyLayout {
    let center: CGPoint
    let outerRadius: CGFloat
    let innerRadius: CGFloat
    private let positions: [Device.ID: CGPoint]
    private let parentOf: [Device.ID: Device.ID]

    static let nodeSize: CGFloat = 46

    /// Skupina zařízení vedle sebe na vnějším okruhu. U síťového prvku jsou to jeho klienti
    /// a prvek sám leží ve vnitřní vrstvě uprostřed jejich výseče.
    private struct Group {
        var hub: Device?
        var members: [Device]
        var slots: Int { max(members.count, hub == nil ? 0 : 1) }
    }

    /// - Parameter dragged: pozice zařízení, která uživatel právě táhne (mají přednost před vším).
    init(size: CGSize, devices: [Device], parents: [Device.ID: Device.ID], dragged: [Device.ID: CGPoint] = [:]) {
        center = CGPoint(x: size.width / 2, y: size.height / 2)
        // Místo na popisky pod uzly.
        let radius = max(120, min(size.width / 2 - 80, size.height / 2 - 70))
        outerRadius = radius
        innerRadius = radius * 0.42
        parentOf = parents

        // Rozbočovačem je i koncové zařízení, na kterém něco visí (border router s Thread zařízeními).
        let parentIDs = Set(parents.values)
        let hubs = devices.filter { ($0.kind.isInfrastructure || parentIDs.contains($0.id)) && parents[$0.id] == nil }
        let hubIDs = Set(hubs.map(\.id))
        var groups: [Group] = hubs.map { hub in
            Group(hub: hub, members: devices.filter { parents[$0.id] == hub.id })
        }
        // Zbytek koncových zařízení seskupíme podle typu jako dřív.
        let leaves = devices.filter { !hubIDs.contains($0.id) && parents[$0.id] == nil }
        for device in leaves {
            if let last = groups.last, last.hub == nil, last.members.last?.kind == device.kind {
                groups[groups.count - 1].members.append(device)
            } else {
                groups.append(Group(hub: nil, members: [device]))
            }
        }

        // Mezi skupinami necháme mezeru, aby bylo vidět seskupení.
        let groupGap = 0.8
        let totalSlots = groups.reduce(0) { $0 + $1.slots }
        let units = Double(totalSlots) + groupGap * Double(groups.count > 1 ? groups.count : 0)
        let step = units > 0 ? 2 * Double.pi / units : 0
        // Při větším počtu zařízení střídáme dva prstence, ať se popisky nepřekrývají.
        let staggered = devices.count - hubs.count > 14

        var result: [Device.ID: CGPoint] = [:]
        let origin = CGPoint(x: size.width / 2, y: size.height / 2)
        func point(_ angle: Double, _ r: CGFloat) -> CGPoint {
            CGPoint(x: origin.x + CGFloat(cos(angle)) * r, y: origin.y + CGFloat(sin(angle)) * r)
        }
        var angle = -Double.pi / 2 + step / 2
        var outerIndex = 0
        for (index, group) in groups.enumerated() {
            if index > 0 { angle += step * groupGap }
            let start = angle
            for member in group.members {
                let r = staggered && outerIndex.isMultiple(of: 2) ? radius * 0.74 : radius
                result[member.id] = point(angle, r)
                angle += step
                outerIndex += 1
            }
            if let hub = group.hub {
                if group.members.isEmpty { angle += step }
                // Prvek doprostřed výseče svých klientů.
                result[hub.id] = point(start + (angle - start - step) / 2, innerRadius)
            }
        }
        // Ručně umístěná zařízení přepíšou automatickou pozici (uložený posun je relativní k poloměru,
        // takže se rozložení škáluje s oknem). Ořízneme je na plochu, aby se po zmenšení okna neztratila.
        let margin = Self.nodeSize / 2 + 4
        for device in devices {
            if let offset = device.mapOffset {
                let p = CGPoint(x: origin.x + offset.x * radius, y: origin.y + offset.y * radius)
                result[device.id] = CGPoint(
                    x: min(max(p.x, margin), max(margin, size.width - margin)),
                    y: min(max(p.y, margin), max(margin, size.height - margin))
                )
            }
        }
        result.merge(dragged) { _, new in new }
        positions = result
    }

    func position(of id: Device.ID) -> CGPoint {
        positions[id] ?? center
    }

    /// Bod, ze kterého vede spojnice k zařízení – jeho síťový prvek, jinak router.
    func parentPosition(of id: Device.ID) -> CGPoint {
        parentOf[id].map(position(of:)) ?? center
    }

    func parent(of id: Device.ID) -> Device.ID? { parentOf[id] }
}

// MARK: - Vrstvy

private struct RadarBackground: View {
    let center: CGPoint
    let radius: CGFloat

    var body: some View {
        Canvas { context, size in
            let gradient = Gradient(colors: [Color.accentColor.opacity(0.10), Color.accentColor.opacity(0.0)])
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - radius * 1.3, y: center.y - radius * 1.3, width: radius * 2.6, height: radius * 2.6)),
                with: .radialGradient(gradient, center: center, startRadius: 0, endRadius: radius * 1.3)
            )
            for fraction in [0.42, 0.74, 1.0] {
                let r = radius * fraction
                let rect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
                context.stroke(Path(ellipseIn: rect), with: .color(.secondary.opacity(0.12)), style: StrokeStyle(lineWidth: 1, dash: [2, 5]))
            }
        }
        .allowsHitTesting(false)
    }
}

private struct ConnectionsCanvas: View {
    let layout: TopologyLayout
    let devices: [Device]
    let highlighted: Device.ID?
    let time: TimeInterval

    var body: some View {
        Canvas { context, _ in
            let kinds = Dictionary(uniqueKeysWithValues: devices.map { ($0.id, $0.kind) })
            for (index, device) in devices.enumerated() {
                let point = layout.position(of: device.id)
                let center = layout.parentPosition(of: device.id)
                let parentKind = layout.parent(of: device.id).flatMap { kinds[$0] } ?? .router
                var path = Path()
                path.move(to: center)
                path.addLine(to: point)

                // Zvýraznění i pro klienty vybraného prvku.
                let isHighlighted = highlighted == device.id || (highlighted != nil && layout.parent(of: device.id) == highlighted)
                if device.isOnline {
                    let shading = GraphicsContext.Shading.linearGradient(
                        Gradient(colors: [parentKind.color.opacity(0.5), device.kind.color.opacity(isHighlighted ? 1 : 0.6)]),
                        startPoint: center, endPoint: point
                    )
                    // Thread = rádiová mesh síť, ne Wi-Fi/kabel → čárkovaná čára.
                    let dash: [CGFloat] = device.isThread ? [5, 4] : []
                    context.stroke(path, with: shading, style: StrokeStyle(lineWidth: isHighlighted ? 2.5 : 1.2, lineCap: .round, dash: dash))

                    // „Pakety“ putující od routeru k zařízení – spící zařízení nekomunikuje.
                    guard !device.isAsleep else { continue }
                    let speed = 0.25 + Double(index % 5) * 0.04
                    let phase = (time * speed + Double(index) * 0.37).truncatingRemainder(dividingBy: 1)
                    let dot = CGPoint(x: center.x + (point.x - center.x) * phase, y: center.y + (point.y - center.y) * phase)
                    let dotSize: CGFloat = isHighlighted ? 5 : 3.5
                    context.fill(
                        Path(ellipseIn: CGRect(x: dot.x - dotSize / 2, y: dot.y - dotSize / 2, width: dotSize, height: dotSize)),
                        with: .color(device.kind.color.opacity(0.9 * sin(phase * .pi)))
                    )
                } else {
                    context.stroke(path, with: .color(.secondary.opacity(isHighlighted ? 0.6 : 0.22)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Uzly

private struct TopologyNode: View {
    let device: Device
    let isSelected: Bool
    let isHovered: Bool
    let labelAbove: Bool

    var body: some View {
        let size = TopologyLayout.nodeSize
        ZStack {
            if isSelected {
                Circle()
                    .stroke(device.kind.color, lineWidth: 2.5)
                    .frame(width: size + 10, height: size + 10)
            }
            DeviceIcon(kind: device.kind, isOnline: device.isOnline, size: size, isThread: device.isThread, isAsleep: device.isAsleep)
                .shadow(color: device.isOnline ? device.kind.color.opacity(isHovered ? 0.6 : 0.3) : .clear, radius: isHovered ? 12 : 6, y: 2)

            if !device.isKnown {
                Text("NOVÉ")
                    .font(.system(size: 8, weight: .heavy))
                    .padding(.horizontal, 4).padding(.vertical, 1.5)
                    .background(.orange, in: Capsule())
                    .foregroundStyle(.white)
                    .offset(x: size * 0.42, y: -size * 0.42)
            }

            VStack(spacing: 1) {
                Text(device.displayName)
                    .font(.caption.weight(.medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                if device.isOnline, device.isAsleep {
                    Text("klidový režim").font(.caption2).foregroundStyle(.secondary)
                } else if let latency = device.lastLatencyMs, device.isOnline, !device.isThisDevice {
                    Text(latency.latencyText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                } else if !device.isOnline {
                    Text("offline").font(.caption2).foregroundStyle(.tertiary)
                }
            }
            .frame(width: 120)
            .fixedSize(horizontal: false, vertical: true)
            .frame(height: 44, alignment: labelAbove ? .bottom : .top)
            .offset(y: labelAbove ? -(size / 2 + 30) : size / 2 + 30)
            .foregroundStyle(device.isOnline ? .primary : .secondary)
        }
        .frame(width: size + 12, height: size + 12)
        .scaleEffect(isHovered ? 1.08 : 1)
        .contentShape(Circle())
        .help("\(device.displayName)\n\(device.ipAddress)")
    }
}

private struct RouterNode: View {
    @Environment(AppModel.self) private var model
    let router: Device?
    let isSelected: Bool

    @State private var pulse = false

    var body: some View {
        let size: CGFloat = 74
        ZStack {
            Circle()
                .stroke(DeviceKind.router.color.opacity(0.5), lineWidth: 2)
                .frame(width: size, height: size)
                .scaleEffect(pulse ? 1.8 : 1)
                .opacity(pulse ? 0 : 0.8)
            if isSelected {
                Circle().stroke(DeviceKind.router.color, lineWidth: 3).frame(width: size + 12, height: size + 12)
            }
            DeviceIcon(kind: .router, size: size)
                .shadow(color: DeviceKind.router.color.opacity(0.45), radius: 16, y: 4)


            VStack(spacing: 1) {
                Text(router?.displayName ?? "Router").font(.callout.weight(.semibold))
                Text(router?.ipAddress ?? model.network?.gateway?.description ?? "").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .fixedSize()
            .offset(y: size / 2 + 22)
        }
        .frame(width: size, height: size)
        // Overlay neovlivní velikost uzlu – router zůstane přesně uprostřed mapy.
        .overlay(alignment: .top) {
            UpstreamStack(hops: model.upstreamHops, status: model.monitor.status, latency: model.monitor.latest(.cloudflare)?.milliseconds)
                .fixedSize()
                .alignmentGuide(.top) { $0[.bottom] + 12 }
        }
        .contentShape(Circle())
        .onAppear {
            withAnimation(.easeOut(duration: 2.2).repeatForever(autoreverses: false)) { pulse = true }
        }
    }
}

/// Internet nahoře a pod ním nadřazené routery (z traceroute) až k naší bráně.
private struct UpstreamStack: View {
    let hops: [IPv4]
    let status: ConnectionStatus
    let latency: Double?

    var body: some View {
        VStack(spacing: 2) {
            InternetPill(status: status, latency: latency)
            ForEach(hops.reversed(), id: \.self) { hop in
                Image(systemName: "chevron.compact.up").font(.caption2).foregroundStyle(.tertiary)
                HStack(spacing: 4) {
                    Image(systemName: "arrow.triangle.branch")
                    Text(hop.description).monospacedDigit()
                    Text("nadřazený router").foregroundStyle(.secondary)
                }
                .font(.caption2)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(DeviceKind.router.color.opacity(0.35), lineWidth: 1))
                .help("Router mezi tvojí bránou a internetem (zjištěno pomocí traceroute)")
            }
        }
    }
}

private struct InternetPill: View {
    let status: ConnectionStatus
    let latency: Double?

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "globe")
            Text(latency.map { $0.latencyText } ?? status.label)
                .monospacedDigit()
        }
        .font(.caption.weight(.medium))
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(status.color.opacity(0.6), lineWidth: 1))
        .foregroundStyle(status.color)
        .fixedSize()
    }
}

private struct Legend: View {
    let devices: [Device]

    var body: some View {
        let counts = Dictionary(grouping: devices, by: \.kind).mapValues(\.count)
        let kinds = counts.keys.sorted { $0.sortOrder < $1.sortOrder }
        if !kinds.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(kinds) { kind in
                    HStack(spacing: 6) {
                        Circle().fill(kind.color).frame(width: 8, height: 8)
                        Text(kind.label).font(.caption)
                        Text("\(counts[kind] ?? 0)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
            .padding(12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(14)
        }
    }
}
