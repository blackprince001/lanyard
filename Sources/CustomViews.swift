import SwiftUI

/// How badges from other apps sit in the overview. People choose, because it's a matter of taste.
enum ExtraLayout: String, CaseIterable, Identifiable {
    case compact, rows, page
    var id: String { rawValue }
    var name: String { ["One Row, Urgent First", "Full-Size Rows", "Their Own Page"][Self.allCases.firstIndex(of: self)!] }

    /// How many full badges and slim strips to show, and how many columns the strips take.
    static func compactPlan(urgent: Int, total: Int) -> (cards: Int, chips: Int, columns: Int) {
        guard total > 4 else { return (total, 0, 0) }
        let cards = min(2, urgent), columns = 4 - cards, room = columns * (cards == 0 ? 2 : 3)
        let rest = total - cards
        return (cards, rest > room ? room - 1 : rest, columns)
    }
}

struct ExtraBadges: View {
    let model: AppModel
    private let four = Array(repeating: GridItem(.flexible(), spacing: Layout.gap), count: 4)

    var body: some View {
        let all = model.customs
        switch model.extraLayout {
        case .page: EmptyView() // Reached from the button beside the notch.
        case .rows:
            let shown = all.count > 8 ? 7 : all.count
            LazyVGrid(columns: four, spacing: Layout.gap) {
                ForEach(all.prefix(shown)) { CustomCard(model: model, badge: $0) }
                if all.count > shown { MoreButton(count: all.count - shown, height: Layout.small) { model.show(.apps) } }
            }
        case .compact:
            let plan = ExtraLayout.compactPlan(urgent: all.filter(\.state.isUrgent).count, total: all.count)
            if plan.columns == 0 {
                LazyVGrid(columns: four, spacing: Layout.gap) { ForEach(all) { CustomCard(model: model, badge: $0) } }
            } else {
                HStack(alignment: .top, spacing: Layout.gap) {
                    ForEach(all.prefix(plan.cards)) { CustomCard(model: model, badge: $0).frame(width: 169.5) }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: plan.columns), spacing: 7) {
                        ForEach(all.dropFirst(plan.cards).prefix(plan.chips)) { CustomChip(model: model, badge: $0) }
                        let left = all.count - plan.cards - plan.chips
                        if left > 0 { MoreButton(count: left, height: 30) { model.show(.apps) } }
                    }
                }
            }
        }
    }
}

struct MoreButton: View {
    let count: Int, height: CGFloat
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text("\(count) more").label(height > 40 ? 16 : 12.5).foregroundStyle(Palette.text)
                .frame(maxWidth: .infinity).frame(height: height)
                .background(Palette.text.opacity(0.12), in: RoundedRectangle(cornerRadius: height > 40 ? 18 : 11, style: .continuous))
        }.buttonStyle(QuietStyle())
    }
}

struct CustomCard: View {
    let model: AppModel, badge: CustomBadge
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var still

    /// The same tilt every time for the same badge.
    private var tilt: Double { [-1.2, 1, -0.8, 1.3][badge.id.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 4] }

    var body: some View {
        Button { model.show(.custom(badge.id)) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Capsule().fill(.white).frame(width: 24, height: 5).frame(maxWidth: .infinity)
                Spacer(minLength: 0)
                HStack {
                    Image(systemName: badge.icon).font(.system(size: 16, weight: .bold)).frame(height: 20)
                    Spacer(minLength: 6)
                    Text(badge.source).label(11).lineLimit(1)
                }
                Text(badge.title).display(19).lineLimit(1).minimumScaleFactor(0.7)
                if let progress = badge.progress {
                    ProgressLine(value: progress, ink: badge.tint.ink, height: 4).padding(.vertical, 5)
                } else {
                    Text(badge.subtitle.isEmpty ? " " : badge.subtitle).label(11.5).lineLimit(1)
                }
            }
            .foregroundStyle(badge.tint.ink)
            .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 9)
            .frame(height: Layout.small)
            .background(badge.tint.color, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(hovering ? 0.22 : 0.1), radius: hovering ? 8 : 3, y: hovering ? 4 : 2)
            .contentShape(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(QuietStyle())
        .rotationEffect(.degrees(hovering && !still ? 0 : tilt))
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: hovering)
        .onHover { hovering = $0 }
        .accessibilityLabel(badge.spoken)
    }
}

struct CustomChip: View {
    let model: AppModel, badge: CustomBadge
    var body: some View {
        Button { model.show(.custom(badge.id)) } label: {
            HStack(spacing: 7) {
                Image(systemName: badge.icon).font(.system(size: 11, weight: .bold))
                Text(badge.title).label(12.5).lineLimit(1)
                Spacer(minLength: 0)
                if let progress = badge.progress { Text("\(Int(progress * 100))%").label(11).monospacedDigit() }
            }
            .foregroundStyle(badge.tint.ink).padding(.horizontal, 11).frame(height: 30)
            .background(badge.tint.color, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(QuietStyle())
        .accessibilityLabel(badge.spoken)
    }
}

extension CustomBadge {
    var spoken: String {
        let progress = progress.map { ", \(Int($0 * 100)) percent" } ?? ""
        return "\(title)\(progress), \(subtitle), from \(source)"
    }
}

struct ProgressLine: View {
    let value: Double, ink: Color, height: CGFloat
    var body: some View {
        Capsule().fill(ink.opacity(0.3)).frame(height: height)
            .overlay(alignment: .leading) { GeometryReader { Capsule().fill(ink).frame(width: max(height, $0.size.width * value)) } }
            .accessibilityHidden(true)
    }
}

/// Shown until you've answered for a new source.
struct RequestStrip: View {
    let model: AppModel, source: String
    var body: some View {
        HStack(spacing: 8) {
            Text("\(source) wants to hang badges here").label(13).lineLimit(1).foregroundStyle(Palette.text)
            Spacer()
            Button("Block") { model.setSource(source, .blocked) }.accessibilityLabel("Block badges from \(source)")
            Button("Allow") { model.setSource(source, .allowed) }.accessibilityLabel("Allow badges from \(source)")
        }
        .buttonStyle(PillStyle(small: true))
        .padding(.leading, 14).padding(.trailing, 8).frame(height: 44)
        .background(Palette.text.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Every badge from other apps.
struct AppsView: View {
    let model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PanelHeader(model: model, title: "From other apps").foregroundStyle(Palette.text)
            if model.customs.isEmpty {
                Text("Nothing here right now.").label(14).foregroundStyle(Palette.text)
            } else {
                let grid = LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Layout.gap), count: 4), spacing: Layout.gap) {
                    ForEach(model.customs) { CustomCard(model: model, badge: $0) }
                }.padding(.vertical, 3)
                // Three rows fit. After that it scrolls, with part of the next row showing to say so.
                if model.customs.count <= 12 { grid } else {
                    ScrollView { grid }.scrollIndicators(.never).frame(height: 3 * (Layout.small + Layout.gap) + 40)
                }
            }
        }
        .padding(.horizontal, 26).padding(.bottom, 26)
    }
}

struct CustomDetail: View {
    let model: AppModel, badge: CustomBadge
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PanelHeader(model: model, title: badge.source)
            if case .number(let value, let caption) = badge.body {
                Text(badge.title).label(15)
                HStack(alignment: .lastTextBaseline) {
                    BigFigures(text: value, size: 64, weight: .regular)
                    Spacer()
                    Text(caption).label(15).lineLimit(2)
                }
            } else {
                Text(badge.title).display(30).lineLimit(1).minimumScaleFactor(0.7)
                if !badge.subtitle.isEmpty { Text(badge.subtitle).label(14).fixedSize(horizontal: false, vertical: true) }
            }
            if let progress = badge.progress {
                HStack(spacing: 12) {
                    ProgressLine(value: progress, ink: badge.tint.ink, height: 8)
                    Text("\(Int(progress * 100))%").label(15).monospacedDigit()
                }.padding(.vertical, 4)
            }
            if case .list(let rows) = badge.body {
                Rows(items: rows.enumerated().map { NumberedRow(id: $0.offset, row: $0.element) }) { item in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.row.title).display(19).lineLimit(1)
                        Text(item.row.subtitle).label(12).lineLimit(1)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            HStack(alignment: .top, spacing: 8) {
                ForEach(Array(badge.actions.enumerated()), id: \.offset) { _, action in
                    switch action {
                    case .link(let label, let url):
                        // The site's name is always in view, so a label can't hide where it goes.
                        VStack(spacing: 4) {
                            Button(label) { model.perform(.join(url)) }.buttonStyle(PillStyle())
                            Text(url.host() ?? "").label(11).lineLimit(1).truncationMode(.head)
                        }
                    case .terminal(let label):
                        if let terminal = badge.terminal, Jump.isTerminal(terminal) {
                            Button(label) { model.perform(.jump(terminal)) }.buttonStyle(PillStyle())
                        }
                    }
                }
                Spacer(minLength: 0)
                Button("Remove") { model.remove(badge) }.buttonStyle(PillStyle())
            }.padding(.top, 4)
        }
        .foregroundStyle(badge.tint.ink)
        .padding(.horizontal, 24).padding(.bottom, 22)
    }

    private struct NumberedRow: Identifiable { var id: Int, row: CustomBadge.ListRow }
}

/// Back on one side of the notch, a name on the other.
struct PanelHeader: View {
    let model: AppModel, title: String
    var body: some View {
        HStack {
            Button { model.show(.overview) } label: {
                Label("Badges", systemImage: "chevron.left").label(13).frame(height: 28)
            }.buttonStyle(QuietStyle())
            Spacer(minLength: model.notch.width + 8)
            Text(title).label(13).lineLimit(1)
        }.frame(height: model.notch.height)
    }
}
