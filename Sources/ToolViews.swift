import SwiftUI

/// One row of tools in the overview, four places wide. The rest are a click away, so the panel always fits.
struct ToolRow: View {
    let model: AppModel
    var body: some View {
        let all = model.toolbox.tools, shown = Self.fitting(all)
        GeometryReader { box in
            let place = (box.size.width - 3 * Layout.gap) / 4
            HStack(spacing: Layout.gap) {
                ForEach(all.prefix(shown)) { ToolTile(model: model, tool: $0).frame(width: $0.places == 2 ? place * 2 + Layout.gap : place) }
                if all.count > shown { MoreButton(count: all.count - shown, height: Layout.tool) { model.show(.tools) }.frame(width: place) }
            }
        }.frame(height: Layout.tool)
    }

    /// How many fit, leaving a place for the "more" button if that isn't all of them.
    static func fitting(_ tools: [Tool]) -> Int {
        if tools.reduce(0, { $0 + $1.places }) <= 4 { return tools.count }
        var used = 0
        return tools.prefix { used += $0.places; return used <= 3 }.count
    }
}

extension Tool {
    /// A slider needs room to slide.
    var places: Int { kind == .slider ? 2 : 1 }
}

struct ToolTile: View {
    let model: AppModel, tool: Tool
    var body: some View {
        if tool.kind == .slider, model.toolbox.look(tool) == .off {
            ToolSlider(box: model.toolbox, tool: tool, fill: tool.tint.color, ink: tool.tint.ink, text: Palette.text)
                .contextMenu { Button("Details") { model.show(.tool(tool.id)) } }
                .accessibilityAction(named: "Details") { model.show(.tool(tool.id)) }
        } else {
            ToolSwitch(model: model, tool: tool)
        }
    }
}

/// Filled up to its level. Drag or click anywhere on it.
struct ToolSlider: View {
    let box: ToolBox, tool: Tool
    let fill: Color, ink: Color, text: Color
    /// Off where the name is already beside it.
    var named = true
    @State private var hovering = false
    @State private var dragging = false
    /// The fill never gets narrower than this, so there's a handle to grab at 0.
    private let end: CGFloat = 11

    var body: some View {
        let level = box.levels[tool.id]
        GeometryReader { space in
            let width = end + (space.size.width - end) * CGFloat(level ?? 0) / 100
            ZStack(alignment: .leading) {
                text.opacity(0.1)
                words(level, text)
                ZStack(alignment: .leading) {
                    fill
                    words(level, ink)
                    Capsule().fill(ink).frame(width: 3, height: hovering || dragging ? 20 : 14).offset(x: width - end / 2 - 1.5)
                        .animation(.easeOut(duration: 0.12), value: hovering || dragging)
                }
                .mask(alignment: .leading) { Rectangle().frame(width: width) }
                .opacity(level == nil ? 0 : 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged {
                    dragging = true
                    box.slide(tool.id, to: Self.level(at: $0.location.x, width: space.size.width, end: end))
                }
                .onEnded { _ in dragging = false })
        }
        .frame(height: Layout.tool)
        .onHover { hovering = $0 }
        .help(tool.subtitle)
        .accessibilityElement()
        .accessibilityLabel(tool.title)
        .accessibilityValue(level.map { "\($0)%" } ?? "")
        .accessibilityHint(tool.subtitle)
        .accessibilityAdjustableAction { change in
            if let level { box.slide(tool.id, to: level + (change == .increment ? 5 : -5)) }
        }
    }

    /// The handle sits under the pointer, and both ends are easy to reach.
    static func level(at x: CGFloat, width: CGFloat, end: CGFloat) -> Int {
        guard width > end else { return 0 }
        return Int((min(1, max(0, (x - end / 2) / (width - end))) * 100).rounded())
    }

    private func words(_ level: Int?, _ color: Color) -> some View {
        HStack(spacing: 8) {
            if named {
                Image(systemName: tool.icon).font(.system(size: 13, weight: .bold)).frame(width: 18)
                Text(tool.title).label(13).lineLimit(1)
            }
            Spacer(minLength: 0)
            if let level { Text("\(level)%").label(12.5).monospacedDigit() }
        }
        .foregroundStyle(color)
        .padding(.leading, 14).padding(.trailing, 14).frame(height: Layout.tool)
    }
}

extension ToolBox {
    enum Look { case off, on, busy, asking, wrong }
    func look(_ tool: Tool) -> Look {
        switch state(tool.id) {
        case .on: .on
        case .starting, .stopping: .busy
        case .off: tool.broken != nil || problems[tool.id] != nil ? .wrong : isAllowed(tool) ? .off : .asking
        }
    }

    func status(_ tool: Tool, _ now: Date) -> String {
        switch state(tool.id) {
        case .off where tool.kind == .slider && look(tool) == .off: levels[tool.id].map { "\($0)%" } ?? "Ready"
        case .off: tool.broken != nil ? "Broken" : problems[tool.id] != nil ? (tool.kind == .slider ? "Has a problem" : "Off, with a problem") : isAllowed(tool) ? "Off" : "Needs your OK"
        case .starting: "Turning on"
        case .on(let since): "On for \(Format.rough(now.timeIntervalSince(since)))"
        case .stopping: "Turning off"
        }
    }
}

/// Filled when it's on. Pressing it flips the switch, unless there's something to read first.
struct ToolSwitch: View {
    let model: AppModel, tool: Tool
    var body: some View {
        let look = model.toolbox.look(tool)
        Button {
            if [.asking, .wrong].contains(look) { model.show(.tool(tool.id)) } else { model.toolbox.press(tool.id) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: tool.icon).font(.system(size: 13, weight: .bold)).frame(width: 18)
                Text(tool.title).label(13).lineLimit(1)
                Spacer(minLength: 0)
                switch look {
                case .on, .off, .busy: Knob(on: look == .on, ink: look == .on ? tool.tint.ink : Palette.text).opacity(look == .busy ? 0.4 : 1)
                case .asking: Text("Review").label(11.5)
                case .wrong: Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12, weight: .bold))
                }
            }
            .foregroundStyle(look == .on ? tool.tint.ink : Palette.text)
            .padding(.leading, 11).padding(.trailing, 10).frame(height: Layout.tool)
            .background(look == .on ? tool.tint.color : Palette.text.opacity(0.1), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .animation(.easeOut(duration: 0.15), value: look)
        }
        .buttonStyle(QuietStyle())
        .contextMenu {
            Button("Details") { model.show(.tool(tool.id)) }
        }
        .help(tool.subtitle)
        .accessibilityLabel(tool.title)
        .accessibilityValue(model.toolbox.status(tool, model.now))
        .accessibilityHint([.asking, .wrong].contains(look) ? "Opens its details" : tool.subtitle)
        .accessibilityAddTraits(.isToggle)
        .accessibilityAction(named: "Details") { model.show(.tool(tool.id)) }
    }
}

/// Reads as on or off without its colour.
struct Knob: View {
    let on: Bool, ink: Color
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        Capsule().strokeBorder(ink, lineWidth: 1.75).background(Capsule().fill(ink.opacity(on ? 0.3 : 0)))
            .frame(width: 28, height: 17)
            .overlay(alignment: on ? .trailing : .leading) { Circle().fill(ink).frame(width: 9, height: 9).padding(4) }
            .animation(still ? nil : .spring(response: 0.25, dampingFraction: 0.8), value: on)
            .accessibilityHidden(true)
    }
}

/// Every tool.
struct ToolsView: View {
    let model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PanelHeader(model: model, title: "Tools")
            if model.toolbox.tools.isEmpty {
                Text("Nothing here right now.").label(14)
            } else {
                Rows(items: model.toolbox.tools) { tool in
                    let look = model.toolbox.look(tool)
                    Row(icon: tool.icon, title: tool.title, subtitle: model.toolbox.status(tool, model.now)) {
                        if tool.kind == .slider {
                            if look == .off {
                                ToolSlider(box: model.toolbox, tool: tool, fill: tool.tint.color, ink: tool.tint.ink, text: Palette.text, named: false).frame(width: 116)
                            }
                        } else if [.on, .off, .busy].contains(look) {
                            Button(look == .on ? "Turn off" : "Turn on") { model.toolbox.press(tool.id) }.disabled(look == .busy)
                                .accessibilityLabel("Turn \(look == .on ? "off" : "on") \(tool.title)")
                        }
                        Button("Details") { model.show(.tool(tool.id)) }.accessibilityLabel("Details of \(tool.title)")
                    }
                }.buttonStyle(PillStyle(small: true))
            }
        }
        .foregroundStyle(Palette.text)
        .padding(.horizontal, 24).padding(.bottom, 22)
    }
}

/// What a tool runs, and where you allow it.
struct ToolDetail: View {
    let model: AppModel, tool: Tool
    @State private var confirming = false
    var body: some View {
        let box = model.toolbox, look = box.look(tool), allowed = box.isAllowed(tool)
        VStack(alignment: .leading, spacing: 12) {
            PanelHeader(model: model, title: box.status(tool, model.now))
            VStack(alignment: .leading, spacing: 4) {
                Text(tool.title).display(30).lineLimit(1).minimumScaleFactor(0.7)
                if !tool.subtitle.isEmpty { Text(tool.subtitle).label(14).fixedSize(horizontal: false, vertical: true) }
            }
            if let broken = tool.broken {
                Text("\(broken) Fix its file, or remove it.").label(13).fixedSize(horizontal: false, vertical: true)
            } else {
                if !allowed {
                    Text(box.allowed[tool.id] == nil ? "It wants to run this command. Allow it only if you know what it does."
                         : "It changed since you allowed it. It wants to run this command, or a file the command uses is different.")
                        .label(13).fixedSize(horizontal: false, vertical: true)
                }
                // All of it, always. The reader keeps commands short enough to fit.
                Text(tool.command).font(.system(size: 12.5, weight: .medium, design: .monospaced))
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(tool.tint.ink.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityLabel("Command: \(tool.command)")
                if tool.kind == .slider {
                    Text("Sliding runs it with a number from 0 to 100 on the end. Opening this panel runs it as it is, to read the level.")
                        .label(13).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let problem = box.problems[tool.id] {
                Label(problem, systemImage: "exclamationmark.triangle.fill").label(13).fixedSize(horizontal: false, vertical: true)
            }
            if tool.kind == .slider, allowed {
                ToolSlider(box: model.toolbox, tool: tool, fill: tool.tint.ink, ink: tool.tint.color, text: tool.tint.ink, named: false)
            }
            HStack(spacing: 8) {
                if tool.broken == nil, !(tool.kind == .slider && allowed) {
                    if allowed || look == .on || look == .busy {
                        Button(look == .on ? "Turn off" : look == .busy ? box.status(tool, model.now) : "Turn on") { box.press(tool.id) }.disabled(look == .busy)
                    } else {
                        Button("Allow") { box.allow(tool) }.accessibilityLabel("Allow \(tool.title) to run this command")
                    }
                }
                Spacer(minLength: 0)
                Button(confirming ? "Really remove?" : "Remove") { if confirming { box.remove(tool.id) } else { confirming = true } }
            }
            .buttonStyle(PillStyle()).padding(.top, 4)
        }
        .foregroundStyle(tool.tint.ink)
        .padding(.horizontal, 24).padding(.bottom, 22)
    }
}
