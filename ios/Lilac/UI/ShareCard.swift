import LilacCore
import SwiftUI

/// The picture itself. Same colours and text size on every phone, so what was previewed is what arrives.
/// 4:5, which chats show whole.
struct ShareCard: View {
    static let size = CGSize(width: 360, height: 450)

    var content: ShareStats
    var name: String?
    /// Already chosen by the person. Nothing is dropped here.
    var shown: [ShareStat]
    var showsExercises: Bool
    var mark = Image("Mark")

    private let ink = Color(red: 0.153, green: 0.114, blue: 0.239)
    private let soft = Color(red: 0.36, green: 0.31, blue: 0.50)
    private let violet = Color(red: 0.435, green: 0.333, blue: 0.761)

    private var figures: [ShareStat] { shown.filter { $0.place == .figure } }
    private var tiles: [ShareStat] { shown.filter { $0.place == .tile } }
    private var badge: ShareStat? { shown.first { $0.place == .badge } }
    private var isWeek: Bool { !content.week.isEmpty }
    private var lists: Bool { showsExercises && !content.exercises.isEmpty }
    /// Little to say, so say it bigger.
    private var isSparse: Bool { !lists && tiles.count < 4 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                mark.resizable().frame(width: 22, height: 22).clipShape(.rect(cornerRadius: 6))
                Text("Lilac").font(.system(size: 14, weight: .semibold, design: .rounded))
                Spacer()
                Text(content.date).font(.system(size: 13, weight: .medium)).foregroundStyle(soft)
            }
            Spacer(minLength: 10)
            heading
            if isWeek { WeekStrip(days: content.week, size: tiles.count > 3 ? 26 : 30, ink: ink, violet: violet).padding(.top, 14) }
            if !figures.isEmpty { figureRow.padding(.top, isWeek ? 14 : 10) }
            if lists { exerciseList.padding(.top, 12) }
            Spacer(minLength: 10)
            if !tiles.isEmpty { tileGrid }
        }
        .foregroundStyle(ink)
        .padding(20)
        .frame(width: Self.size.width, height: Self.size.height)
        .background { backdrop }
        .clipped()
        .environment(\.colorScheme, .light)
        .environment(\.dynamicTypeSize, .large)
    }

    @ViewBuilder private var heading: some View {
        if isWeek {
            HStack(alignment: .firstTextBaseline) {
                Text(content.title).font(.system(size: 30, weight: .bold, design: .rounded)).fixedSize()
                Spacer()
                if let name { Text(name).font(.system(size: 15, weight: .semibold)).foregroundStyle(violet).lineLimit(1) }
            }
        } else if lists || tiles.count > 5 {
            HStack(spacing: 12) { icon(50); titles(27) }
        } else {
            VStack(alignment: .leading, spacing: 12) { icon(isSparse ? 84 : 58); titles(isSparse ? 44 : 36) }
        }
        if let badge {
            Label("\(badge.value) \(badge.label)", systemImage: "arrow.up.right").font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 11).padding(.vertical, 6).foregroundStyle(violet).background(.white.opacity(0.75), in: .capsule).padding(.top, 8)
        }
    }

    private func icon(_ size: CGFloat) -> some View {
        Image(systemName: content.symbol).font(.system(size: size * 0.44, weight: .semibold)).foregroundStyle(.white)
            .frame(width: size, height: size).background(violet, in: .circle)
    }

    private func titles(_ size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            if let name { Text(name).font(.system(size: 15, weight: .semibold)).foregroundStyle(violet).lineLimit(1) }
            Text(content.title).font(.system(size: size, weight: .bold, design: .rounded)).lineLimit(2).minimumScaleFactor(0.6)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var figureRow: some View {
        HStack(alignment: .top, spacing: isWeek ? 8 : 22) {
            ForEach(figures) { f in
                VStack(alignment: .leading, spacing: 0) {
                    value(f, size: isWeek ? 28 : lists ? 32 : figures.count > 2 ? 34 : isSparse ? 54 : 46)
                    if isWeek { Text(f.label).font(.system(size: 11, weight: .medium)).foregroundStyle(soft).lineLimit(1).minimumScaleFactor(0.7) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: isWeek ? .infinity : nil, alignment: .leading)
            }
        }
    }

    private func value(_ s: ShareStat, size: CGFloat) -> some View {
        (Text(s.value).font(.system(size: size, weight: .bold, design: .rounded))
            + Text(s.unit.map { " \($0)" } ?? "").font(.system(size: max(12, size * 0.5), weight: .semibold, design: .rounded)))
            .lineLimit(1).minimumScaleFactor(0.5)
    }

    private var exerciseList: some View {
        let first = content.exercises.prefix(badge != nil && tiles.count > 2 ? 2 : content.exercises.count > 4 ? 3 : 4), more = content.exercises.count - first.count
        return VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(first.enumerated()), id: \.offset) { _, e in
                HStack(spacing: 10) {
                    Text(e.name).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(e.detail).monospacedDigit().foregroundStyle(soft).fixedSize()
                }
            }
            Text((more > 0 ? "and \(more) more, " : "") + "\(content.sets) sets").foregroundStyle(soft)
        }
        .font(.system(size: 13, weight: .medium))
    }

    private var tileGrid: some View {
        let columns = tiles.count == 1 ? 1 : tiles.count == 2 || tiles.count == 4 ? 2 : 3
        let rows = stride(from: 0, to: tiles.count, by: columns).map { Array(tiles[$0..<min($0 + columns, tiles.count)]) }
        return VStack(spacing: 8) {
            ForEach(rows, id: \.first?.id) { row in
                HStack(spacing: 8) {
                    ForEach(row) { t in
                        VStack(alignment: .leading, spacing: 1) {
                            value(t, size: isSparse ? 28 : 22)
                            Text(t.label).font(.system(size: 12, weight: .medium)).foregroundStyle(soft).lineLimit(2).minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(.white.opacity(0.72), in: .rect(cornerRadius: 16))
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The four petals of the app's mark, large and cut off by the corner.
    private var backdrop: some View {
        ZStack(alignment: .topTrailing) {
            LinearGradient(colors: [Color(red: 0.925, green: 0.894, blue: 0.988), Color(red: 0.76, green: 0.69, blue: 0.945)], startPoint: .top, endPoint: .bottom)
            ZStack {
                ForEach(0..<4, id: \.self) { i in
                    Circle().fill(Color(red: 0.52, green: 0.41, blue: 0.83).opacity(i == 0 || i == 3 ? 0.17 : 0.11)).frame(width: 164, height: 164)
                        .offset(x: i % 2 == 0 ? -76 : 76, y: i < 2 ? -76 : 76)
                }
            }
            .frame(width: 0, height: 0).offset(x: -84, y: 122)
        }
    }
}

/// Seven columns, one circle for each thing that got done. A quiet day is a small dot, not a gap to explain.
private struct WeekStrip: View {
    var days: [ShareDay]
    var size: CGFloat
    var ink: Color
    var violet: Color

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(days) { d in
                VStack(spacing: 4) {
                    if d.done.isEmpty { Circle().fill(violet.opacity(0.3)).frame(width: 8, height: 8).frame(height: size) }
                    if d.done.count > 3 { Text("+\(d.done.count - 2)").font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(violet).frame(width: size, height: size).background(.white.opacity(0.75), in: .circle) }
                    ForEach(Array(d.done.prefix(d.done.count > 3 ? 2 : 3).enumerated().reversed()), id: \.offset) { _, k in
                        Image(systemName: k.symbol).font(.system(size: size * 0.43, weight: .semibold))
                            .foregroundStyle(k == .walk ? violet : .white).frame(width: size, height: size)
                            .background(k == .walk ? AnyShapeStyle(.white.opacity(0.75)) : AnyShapeStyle(violet), in: .circle)
                    }
                    Text(d.day.weekday.short).font(.system(size: 12, weight: .semibold)).foregroundStyle(ink)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}
