import NetworkerCore
import SwiftUI

/// Kulatá ikona zařízení v barvě typu.
struct DeviceIcon: View {
    let kind: DeviceKind
    var isOnline = true
    var size: CGFloat = 28
    /// Zařízení v Thread síti – v pravém dolním rohu dostane odznak.
    var isThread = false
    /// Klidový režim (PlayStation) – v pravém horním rohu dostane měsíc.
    var isAsleep = false

    var body: some View {
        ZStack {
            Circle()
                .fill(kind.gradient)
                .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 1))
            Image(systemName: kind.symbol)
                .font(.system(size: size * 0.46, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .overlay(alignment: .bottomTrailing) {
            if isThread {
                ThreadBadge(size: max(11, size * 0.42))
                    .offset(x: size * 0.08, y: size * 0.08)
            }
        }
        .saturation(isOnline ? (isAsleep ? 0.5 : 1) : 0)
        .opacity(isOnline ? (isAsleep ? 0.8 : 1) : 0.55)
        .overlay(alignment: .topTrailing) {
            if isAsleep && isOnline {
                SleepBadge(size: max(11, size * 0.42))
                    .offset(x: size * 0.08, y: -size * 0.08)
            }
        }
    }
}

/// Odznak klidového režimu – měsíc na tmavém kruhu.
struct SleepBadge: View {
    var size: CGFloat = 14

    var body: some View {
        Image(systemName: "moon.fill")
            .font(.system(size: size * 0.55, weight: .bold))
            .foregroundStyle(.yellow)
            .frame(width: size, height: size)
            .background(Color.indigo, in: Circle())
            .overlay(Circle().strokeBorder(.white, lineWidth: max(1, size * 0.09)))
            .help("Klidový režim")
    }
}

/// Odznak Thread zařízení – logo Thread (asset `ThreadLogo`, šablona: kruh s vyříznutým „t“).
struct ThreadBadge: View {
    static let color = Color(red: 0.16, green: 0.2, blue: 0.32)
    var size: CGFloat = 14

    var body: some View {
        Image("ThreadLogo")
            .resizable()
            .renderingMode(.template)
            .foregroundStyle(Self.color)
            .frame(width: size, height: size)
            // Bílý podklad prosvítá vyříznutým „t“ a dělá zároveň lem kolem odznaku.
            .padding(max(1, size * 0.09))
            .background(.white, in: Circle())
            .help("Thread zařízení")
    }
}

struct StatusDot: View {
    let isOnline: Bool
    var isAsleep = false
    var size: CGFloat = 8

    private var color: Color {
        guard isOnline else { return .secondary.opacity(0.5) }
        return isAsleep ? .indigo : .green
    }

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .shadow(color: isOnline ? color.opacity(0.6) : .clear, radius: 3)
    }
}

/// Karta s jednou metrikou.
struct StatCard: View {
    let title: String
    let value: String
    var detail: String?
    var symbol: String
    var tint: Color = .accentColor

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .labelStyle(TintedIconLabelStyle(tint: tint))
            Text(value)
                .font(.system(size: 28, weight: .semibold, design: .rounded))
                .contentTransition(.numericText())
                .monospacedDigit()
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator.opacity(0.5)))
    }
}

struct TintedIconLabelStyle: LabelStyle {
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.foregroundStyle(tint)
            configuration.title
        }
    }
}

/// Malý štítek („chip“).
struct Chip: View {
    let text: String
    var tint: Color = .secondary

    var body: some View {
        Text(text)
            .font(.caption)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.14), in: Capsule())
            .foregroundStyle(tint == .secondary ? Color.primary : tint)
    }
}

/// Jednoduchý flow layout pro chipy.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(proposal: proposal, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + CGFloat(max(rows.count - 1, 0)) * spacing
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(proposal: ProposedViewSize(width: bounds.width, height: nil), subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(proposal: ProposedViewSize, subviews: Subviews) -> [Row] {
        let maxWidth = proposal.width ?? .infinity
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if rows[rows.count - 1].width + size.width > maxWidth, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows
    }
}
