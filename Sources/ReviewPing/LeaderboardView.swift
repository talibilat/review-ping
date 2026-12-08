import AppKit
import Charts
import ReviewPingCore
import SwiftUI

/// The tabs at the top of the dropdown.
enum DropdownTab: String, CaseIterable, Identifiable {
    case main, prCheck, leaderboard

    var id: String { rawValue }

    var title: String {
        switch self {
        case .main: "Main"
        case .prCheck: "PR Check"
        case .leaderboard: "Leaderboard"
        }
    }

    var symbol: String {
        switch self {
        case .main: "tray.full.fill"
        case .prCheck: "checklist"
        case .leaderboard: "trophy.fill"
        }
    }
}

struct DropdownTabBar: View {
    @Binding var selection: DropdownTab
    @Namespace private var indicator

    var body: some View {
        HStack(spacing: 2) {
            ForEach(DropdownTab.allCases) { tab in
                let isOn = tab == selection
                Button {
                    withAnimation(.snappy(duration: 0.25)) { selection = tab }
                } label: {
                    Label(tab.title, systemImage: tab.symbol)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(isOn ? Color.primary : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background {
                            if isOn {
                                Capsule()
                                    .fill(.white.opacity(0.12))
                                    .overlay(Capsule().strokeBorder(.white.opacity(0.10)))
                                    .matchedGeometryEffect(id: "tab", in: indicator)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(3)
        .background(.secondary.opacity(0.10), in: Capsule())
    }
}

struct LeaderboardView: View {
    let state: ReviewPingState
    @State private var period: LeaderboardPeriod = .week
    /// Shows PRs over time as a line instead of the ranking.
    @State private var showsTrend = Demo.screen == .trend

    private var summary: LeaderboardSummary { state.leaderboard(for: period) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            periodPicker

            if let problem = state.leaderboardProblem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if state.leaderboardLoadedAt == nil {
                loading
            } else if summary.people.isEmpty {
                emptyState
            } else {
                if showsTrend {
                    TrendChart(lines: state.trendLines(for: period), period: period, me: state.githubLogin)
                        .id(period)
                        .transition(.opacity)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            Podium(people: Array(summary.people.prefix(3)), me: state.githubLogin)
                            RankList(people: Array(summary.people.enumerated()), top: summary.people[0].total, me: state.githubLogin)
                        }
                        .padding(.bottom, 4)
                        .id(period)
                    }
                    .scrollIndicators(.hidden)
                    .transition(.opacity)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .task { await state.loadLeaderboard() }
    }

    private var periodPicker: some View {
        HStack(spacing: 6) {
            ForEach(LeaderboardPeriod.allCases) { option in
                let isOn = option == period
                Button {
                    withAnimation(.snappy(duration: 0.3)) { period = option }
                } label: {
                    Text(option.label)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .foregroundStyle(isOn ? Color.black : Color.secondary)
                        .background(isOn ? Color.white : Color.secondary.opacity(0.10), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
            Spacer()
            Text("\(summary.totalPRs) PRs")
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
            Button {
                withAnimation(.snappy(duration: 0.3)) { showsTrend.toggle() }
            } label: {
                Image(systemName: showsTrend ? "chart.bar.fill" : "chart.xyaxis.line")
                    .font(.caption.weight(.semibold))
                    .frame(width: 26, height: 22)
                    .foregroundStyle(showsTrend ? Color.black : Color.primary)
                    .background(showsTrend ? Color.white : Color.secondary.opacity(0.10), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(showsTrend ? "Show the ranking" : "Show each person's PRs over time")
            .accessibilityLabel(showsTrend ? "Show the ranking" : "Show PRs over time")
        }
    }

    private var loading: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Counting PRs in \(state.leaderboardOrg)...")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var emptyState: some View {
        Label("No PRs opened in \(state.leaderboardOrg) in the last \(period.label).", systemImage: "moon.zzz")
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - Podium

private enum Medal {
    static func color(_ rank: Int) -> Color {
        switch rank {
        case 1: Color(red: 1.00, green: 0.77, blue: 0.20)
        case 2: Color(red: 0.78, green: 0.81, blue: 0.86)
        default: Color(red: 0.86, green: 0.55, blue: 0.33)
        }
    }

    static func emoji(_ rank: Int) -> String {
        switch rank {
        case 1: "🥇"
        case 2: "🥈"
        default: "🥉"
        }
    }
}

private struct Podium: View {
    let people: [LeaderboardSummary.Person]
    let me: String

    var body: some View {
        // Second, first, third, so the winner stands in the middle.
        let order = [1, 0, 2].filter { $0 < people.count }
        HStack(alignment: .bottom, spacing: 10) {
            ForEach(order, id: \.self) { index in
                PodiumStep(rank: index + 1, person: people[index], isMe: people[index].login.lowercased() == me.lowercased())
            }
        }
        .frame(maxWidth: .infinity)
        // Room for the crown above first place, which the scroll view would cut off.
        .padding(.top, 18)
    }
}

private struct PodiumStep: View {
    let rank: Int
    let person: LeaderboardSummary.Person
    let isMe: Bool
    @State private var risen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var height: CGFloat {
        switch rank {
        case 1: 78
        case 2: 56
        default: 42
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .top) {
                Avatar(login: person.login, url: person.avatarURL, size: rank == 1 ? 54 : 44)
                    .overlay(Circle().strokeBorder(Medal.color(rank), lineWidth: 2.5))
                    .shadow(color: Medal.color(rank).opacity(rank == 1 ? 0.55 : 0.25), radius: rank == 1 ? 12 : 6)
                if rank == 1 {
                    Text("👑")
                        .font(.system(size: 18))
                        .offset(y: -16)
                        .rotationEffect(.degrees(-12))
                }
            }
            Text(isMe ? "You" : person.login)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.tail)
                .help(person.login)
            VStack(spacing: 2) {
                Text(Medal.emoji(rank))
                    .font(.system(size: 16))
                Text("\(person.total)")
                    .font(.system(size: rank == 1 ? 22 : 18, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text(person.total == 1 ? "PR" : "PRs")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: risen ? height + 26 : 26, alignment: .top)
            .padding(.top, 8)
            .background(
                LinearGradient(
                    colors: [Medal.color(rank).opacity(0.30), Medal.color(rank).opacity(0.04)],
                    startPoint: .top, endPoint: .bottom
                ),
                in: UnevenRoundedRectangle(topLeadingRadius: 12, topTrailingRadius: 12, style: .continuous)
            )
            .overlay(alignment: .top) {
                UnevenRoundedRectangle(topLeadingRadius: 12, topTrailingRadius: 12, style: .continuous)
                    .strokeBorder(Medal.color(rank).opacity(0.35), lineWidth: 1)
            }
            .clipped()
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Number \(rank), \(person.login), \(person.total) PRs")
        .onAppear {
            if reduceMotion {
                risen = true
            } else {
                withAnimation(.spring(response: 0.55, dampingFraction: 0.7).delay(Double(3 - rank) * 0.08)) { risen = true }
            }
        }
    }
}

// MARK: - Everyone else

private struct RankList: View {
    let people: [EnumeratedSequence<[LeaderboardSummary.Person]>.Element]
    let top: Int
    let me: String

    var body: some View {
        VStack(spacing: 4) {
            ForEach(people, id: \.element.login) { index, person in
                RankRow(rank: index + 1, person: person, top: top, isMe: person.login.lowercased() == me.lowercased())
            }
        }
    }
}

private struct RankRow: View {
    let rank: Int
    let person: LeaderboardSummary.Person
    let top: Int
    let isMe: Bool
    @State private var grown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            Text("\(rank)")
                .font(.caption.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 18, alignment: .trailing)
            Avatar(login: person.login, url: person.avatarURL, size: 22)
            Text(isMe ? "\(person.login) (you)" : person.login)
                .font(.callout.weight(isMe ? .semibold : .regular))
                .lineLimit(1)
                .frame(width: 128, alignment: .leading)
            GeometryReader { proxy in
                Capsule()
                    .fill(LinearGradient(colors: [Color(red: 0.34, green: 0.76, blue: 1.0), Color(red: 0.35, green: 0.83, blue: 0.60)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: grown ? max(6, proxy.size.width * CGFloat(person.total) / CGFloat(max(top, 1))) : 6)
                    .frame(maxHeight: .infinity)
            }
            .frame(height: 6)
            Text("\(person.total)")
                .font(.callout.weight(.semibold))
                .monospacedDigit()
                .frame(minWidth: 22, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(isMe ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Number \(rank), \(person.login), \(person.total) PRs")
        .onAppear {
            if reduceMotion { grown = true } else {
                withAnimation(.easeOut(duration: 0.5).delay(min(Double(rank) * 0.02, 0.3))) { grown = true }
            }
        }
    }
}

// MARK: - Trend

/// One colour per line, picked by rank so the leader always gets the first one.
private enum LineColor {
    static let all: [Color] = [
        Color(red: 0.34, green: 0.76, blue: 1.00),
        Color(red: 0.35, green: 0.83, blue: 0.60),
        Color(red: 1.00, green: 0.77, blue: 0.20),
        Color(red: 1.00, green: 0.38, blue: 0.38),
        Color(red: 0.69, green: 0.55, blue: 1.00),
        Color(red: 1.00, green: 0.60, blue: 0.30),
        Color(red: 1.00, green: 0.45, blue: 0.75),
        Color(red: 0.30, green: 0.85, blue: 0.85),
    ]

    static func at(_ index: Int) -> Color { all[index % all.count] }
}

/// Each person's running total of PRs across the period, with their photo at
/// the end of their line. Hovering a line names its owner and lifts it above
/// the others.
private struct TrendChart: View {
    let lines: [TrendLine]
    let period: LeaderboardPeriod
    let me: String
    @State private var hovered: String?
    @State private var pointer: CGPoint = .zero
    @State private var revealed: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hoveredLine: (line: TrendLine, color: Color)? {
        guard let hovered, let index = lines.firstIndex(where: { $0.login == hovered }) else { return nil }
        return (lines[index], LineColor.at(index))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Running total")
                    .font(.headline)
                Spacer()
                Text(stepText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            chart
                .mask(alignment: .leading) {
                    Rectangle().scaleEffect(x: revealed, anchor: .leading)
                }
                .overlay(alignment: .topLeading) {
                    GeometryReader { geometry in tooltip(in: geometry.size) }
                }
        }
        .padding(12)
        .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onAppear {
            if reduceMotion {
                revealed = 1
            } else {
                withAnimation(.easeOut(duration: 0.7)) { revealed = 1 }
            }
        }
    }

    private var chart: some View {
        // The hovered line is drawn last so it sits on top.
        let order = lines.indices.filter { lines[$0].login != hovered } + lines.indices.filter { lines[$0].login == hovered }
        return Chart {
            ForEach(order, id: \.self) { index in
                let line = lines[index]
                let color = LineColor.at(index)
                let isFaded = hovered != nil && hovered != line.login
                ForEach(line.points) { point in
                    LineMark(x: .value("Time", point.date), y: .value("PRs", point.total), series: .value("Person", line.login))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: hovered == line.login ? 3 : 2, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(color.opacity(isFaded ? 0.15 : 1))
                }
                .accessibilityLabel(line.login)
                .accessibilityValue("\(line.total) PRs")
                if let last = line.points.last {
                    PointMark(x: .value("Time", last.date), y: .value("PRs", last.total))
                        .symbolSize(0)
                        .annotation(position: .trailing, alignment: .center, spacing: 2) {
                            Avatar(login: line.login, url: line.avatarURL, size: 18)
                                .overlay(Circle().strokeBorder(color, lineWidth: 1.5))
                                .opacity(isFaded ? 0.3 : 1)
                                .scaleEffect(hovered == line.login ? 1.2 : 1)
                        }
                }
            }
        }
        .chartLegend(.hidden)
        .chartXScale(range: .plotDimension(endPadding: 24))
        .chartXAxis {
            AxisMarks(values: axisDates) { value in
                AxisGridLine().foregroundStyle(.white.opacity(0.06))
                AxisValueLabel {
                    if let date = value.as(Date.self) { Text(label(for: date)) }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(.white.opacity(0.06))
                AxisValueLabel()
            }
        }
        .chartYScale(domain: 0...max(4, Double(lines.first?.total ?? 0) * 1.1))
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case let .active(location):
                            pointer = location
                            let found = nearestLine(to: location, proxy: proxy, plot: proxy.plotFrame.map { geometry[$0] })
                            if found != hovered {
                                withAnimation(.easeOut(duration: 0.15)) { hovered = found }
                            }
                        case .ended:
                            withAnimation(.easeOut(duration: 0.15)) { hovered = nil }
                        }
                    }
            }
        }
        .animation(.easeOut(duration: 0.15), value: hovered)
    }

    /// The hovered person's name and total, just above the pointer and kept inside the chart.
    @ViewBuilder
    private func tooltip(in bounds: CGSize) -> some View {
        if let hoveredLine {
            HStack(spacing: 6) {
                Avatar(login: hoveredLine.line.login, url: hoveredLine.line.avatarURL, size: 16)
                Text(hoveredLine.line.login.lowercased() == me.lowercased() ? "\(hoveredLine.line.login) (you)" : hoveredLine.line.login)
                    .font(.caption.weight(.semibold))
                Text("\(hoveredLine.line.total)")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(hoveredLine.color)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.10)))
            .fixedSize()
            .alignmentGuide(.leading) { size in -min(max(0, pointer.x - size.width / 2), bounds.width - size.width) }
            .alignmentGuide(.top) { size in -max(0, pointer.y - size.height - 12) }
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    /// The line closest to the pointer, if it's within a few points of it.
    private func nearestLine(to location: CGPoint, proxy: ChartProxy, plot: CGRect?) -> String? {
        guard let plot else { return nil }
        let x = min(max(location.x, plot.minX), plot.maxX) - plot.minX
        guard let date: Date = proxy.value(atX: x) else { return nil }
        var best: (login: String, distance: CGFloat)?
        for line in lines {
            guard let y = proxy.position(forY: total(of: line, at: date)) else { continue }
            let distance = abs(plot.minY + y - location.y)
            if distance < (best?.distance ?? 14) { best = (line.login, distance) }
        }
        return best?.login
    }

    /// The line's height at `date`, straight between its points.
    private func total(of line: TrendLine, at date: Date) -> Double {
        guard let first = line.points.first, let last = line.points.last else { return 0 }
        if date <= first.date { return Double(first.total) }
        if date >= last.date { return Double(last.total) }
        guard let after = line.points.firstIndex(where: { $0.date >= date }), after > 0 else { return 0 }
        let a = line.points[after - 1], b = line.points[after]
        let progress = date.timeIntervalSince(a.date) / b.date.timeIntervalSince(a.date)
        return Double(a.total) + Double(b.total - a.total) * progress
    }

    /// Labels counted back from now: every day for a week, every other step
    /// for a day or a month so they fit. A day and a week skip the start,
    /// which has the same label as now.
    private var axisDates: [Date] {
        let dates = lines.first?.points.map(\.date) ?? []
        guard dates.count > 1 else { return dates }
        let indices = stride(from: dates.count - 1, through: period == .month ? 0 : 1, by: period == .week ? -1 : -2)
        return indices.map { dates[$0] }
    }

    private var stepText: String {
        switch period {
        case .day: "Every 3 hours"
        case .week: "Every day"
        case .month: "Every 3 days"
        }
    }

    private func label(for date: Date) -> String {
        switch period {
        case .day: date.formatted(.dateTime.hour(.defaultDigits(amPM: .abbreviated)))
        case .week: date.formatted(.dateTime.weekday(.abbreviated))
        case .month: date.formatted(.dateTime.day().month(.abbreviated))
        }
    }
}

// MARK: - Avatar

private struct Avatar: View {
    let login: String
    let url: String?
    let size: CGFloat

    var body: some View {
        AsyncImage(url: url.flatMap { URL(string: $0.contains("?") ? "\($0)&s=96" : "\($0)?s=96") }) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Text(login.prefix(1).uppercased())
                .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(hue: hue, saturation: 0.55, brightness: 0.65))
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private var hue: Double {
        Double(login.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }) / 360
    }
}
