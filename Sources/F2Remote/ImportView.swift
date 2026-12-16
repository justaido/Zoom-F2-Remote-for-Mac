import SwiftUI
import AppKit
import F2Kit

struct ImportView: View {
    @EnvironmentObject var m: AppModel
    enum Filter: String, CaseIterable { case all = "ALL", new = "NEW", library = "IN LIBRARY", noLog = "NO LOG" }
    @State private var filter: Filter = .all
    @State private var anchor: Int?
    @State private var drag: DragState?
    @State private var confirm: ConfirmRequest?

    private struct DragState {
        var start: CGPoint
        var current: CGPoint
        var selecting: Bool
        var before: Set<String>
    }

    private let rowHeight: CGFloat = 36
    private let cols: [CGFloat] = [40, 170, 120, 140, 100, 90, 160]

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: m.card == nil && m.link == .ready ? "F2 FILES" : "SD CARD IMPORT") {
                HudButton(label: "OPEN FOLDER", color: Theme.mid, height: 28) { m.revealImports() }
            }
            if m.card == nil && m.link == .ready {
                F2CardBrowser()
            } else if m.card == nil {
                VStack(spacing: 10) {
                    Text("NO F2 CARD MOUNTED").font(.obel(20))
                    Text("INSERT THE SD CARD IN A CARD READER, OR CONNECT THE F2 OVER BLUETOOTH TO SEE WHAT IS ON IT.")
                        .font(.obel(12)).foregroundStyle(Theme.dim)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                header
                HLine()
                table.padding(.horizontal, 20).padding(.top, 14)
                footer
            }
        }
        .modifier(ConfirmOverlay(request: $confirm))
        .modifier(WindowChrome(minSize: WindowSize.importerMin))
    }

    private var rows: [CardClip] {
        m.clips.filter {
            switch filter {
            case .all: return true
            case .new: return !$0.imported
            case .library: return $0.imported
            case .noLog: return $0.take == nil
            }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                (Text(m.card?.lastPathComponent ?? "") + Text(" / \(m.clips.count) FILES").foregroundStyle(Theme.dim))
                    .font(.obel(20, .bold)).tracking(2)
                Text("COPY NEVER CHANGES THE CARD · COPIES GO TO \((m.importFolderPath as NSString).abbreviatingWithTildeInPath)/<SESSION>/")
                    .font(.obel(11)).foregroundStyle(Theme.dim)
            }
            Spacer()
            HStack(spacing: 6) {
                ForEach(Filter.allCases, id: \.self) { f in Seg(label: "\(f.rawValue) \(count(f))", selected: filter == f) { filter = f } }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
    }

    private func count(_ f: Filter) -> Int {
        switch f {
        case .all: return m.clips.count
        case .new: return m.newCount
        case .library: return m.clips.count - m.newCount
        case .noLog: return m.clips.filter { $0.take == nil }.count
        }
    }

    // MARK: Table

    private var allShownSelected: Bool { !rows.isEmpty && rows.allSatisfy { m.selected.contains($0.key) } }
    private var someShownSelected: Bool { rows.contains { m.selected.contains($0.key) } }

    private var table: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                // Select all / none for the rows shown.
                Button {
                    if allShownSelected { rows.forEach { m.selected.remove($0.key) } } else { rows.forEach { m.selected.insert($0.key) } }
                } label: {
                    Box(state: allShownSelected ? .on : someShownSelected ? .mixed : .off, tint: Theme.select)
                        .frame(width: cols[0], height: 38, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Select all / none")
                cell("FILE", 1); cell("F2 STAMP", 2); cell("TC · \(m.fps.rawValue) FPS", 3)
                cell("SHIFT", 4); cell("LENGTH", 5); cell("SOURCE", 6)
                Text("STATUS").frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.obel(11)).tracking(1.2).foregroundStyle(Theme.dim)
            .padding(.horizontal, 12).frame(height: 38).background(Rectangle().fill(Color(hex: 0x121210)))
            .overlay(alignment: .bottom) { HLine() }
            Scroll {
                LazyVStack(spacing: 0) {
                    ForEach(lines) { l in
                        switch l.kind {
                        case .header(let g, let keys): header(g, keys: keys)
                        case .clip(let c, let i): row(c, index: i)
                        }
                    }
                }
                .overlay(alignment: .topLeading) { marquee }
                .coordinateSpace(name: "rows")
                .gesture(dragSelect)
            }
        }
        .overlay(Rectangle().stroke(Theme.line))
    }

    private func cell(_ t: String, _ i: Int) -> some View { Text(t).frame(width: cols[i], alignment: .leading) }

    /// Rows interleaved with one header per session. Headers have row height so drag maths stays simple.
    struct Line: Identifiable {
        enum Kind { case header(AppModel.SessionGroup, [String]), clip(CardClip, Int) }
        let id: String
        let kind: Kind
        var clipKey: String? { if case .clip(let c, _) = kind { return c.key }; return nil }
    }

    private var lines: [Line] {
        var out: [Line] = []
        var current: String?
        let list = rows
        let groups = list.map { m.sessionGroup($0) }
        for (i, c) in list.enumerated() {
            let g = groups[i]
            if g.id != current {
                current = g.id
                let keys = zip(list, groups).filter { $0.1.id == g.id }.map { $0.0.key }
                out.append(Line(id: "h-" + g.id, kind: .header(g, keys)))
            }
            out.append(Line(id: c.key, kind: .clip(c, i)))
        }
        return out
    }

    private func header(_ g: AppModel.SessionGroup, keys: [String]) -> some View {
        let n = keys.filter { m.selected.contains($0) }.count
        return HStack(spacing: 0) {
            Box(state: n == 0 ? .off : n == keys.count ? .on : .mixed, tint: Theme.select).frame(width: cols[0], alignment: .leading)
            Text(g.title).font(.obel(11, .bold)).tracking(1.6).foregroundStyle(Theme.bone)
            Text("   \(keys.count) TAKE\(keys.count == 1 ? "" : "S")").font(.obel(11)).tracking(1.2).foregroundStyle(Theme.dim)
            Spacer()
            Text("→ \(g.folder)/").font(.obel(11)).foregroundStyle(Theme.dim)
        }
        .lineLimit(1)
        .padding(.horizontal, 12).frame(height: rowHeight)
        .background(Rectangle().fill(Color(hex: 0x16150F)))
        .overlay(alignment: .top) { HLine() }
        .overlay(alignment: .bottom) { HLine(color: Theme.hair) }
        .contentShape(Rectangle())
        .onTapGesture {
            if n == keys.count { keys.forEach { m.selected.remove($0) } } else { keys.forEach { m.selected.insert($0) } }
        }
        .help("Select or deselect this session")
    }

    private func row(_ c: CardClip, index: Int) -> some View {
        let isNew = !c.imported
        let on = m.selected.contains(c.key)
        let text = isNew ? Theme.bone : Theme.mid
        return HStack(spacing: 0) {
            Box(state: on ? .on : .off, tint: Theme.select).frame(width: cols[0], alignment: .leading)
            HStack(spacing: 8) {
                Text(c.name).foregroundStyle(text)
                if isNew { Text("NEW").font(.obel(9)).tracking(1.2).foregroundStyle(Theme.dim) }
            }.frame(width: cols[1], alignment: .leading)
            Text(c.stamp.map { Timecode.string(date: $0, fps: m.fps) } ?? "—").foregroundStyle(Theme.dim).frame(width: cols[2], alignment: .leading)
            Text((c.correctedStart ?? c.stamp).map { Timecode.string(date: $0, fps: m.fps) } ?? "—")
                .foregroundStyle(c.take == nil ? Theme.amber : text).frame(width: cols[3], alignment: .leading)
            Text(c.shift.map { String(format: "%+.3f s", $0) } ?? "—").foregroundStyle(text).frame(width: cols[4], alignment: .leading)
            Text(Timecode.duration(c.info.duration)).foregroundStyle(text).frame(width: cols[5], alignment: .leading)
            Text(c.take?.accuracyLabel ?? "NO LOG").foregroundStyle(Theme.dim).frame(width: cols[6], alignment: .leading)
            Text(status(c)).font(.obel(11)).tracking(0.8)
                .foregroundStyle(c.take == nil ? Theme.amber : isNew ? Theme.bone : Theme.dim)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.obel(13)).lineLimit(1)
        .padding(.horizontal, 12).frame(height: rowHeight)
        .background(Rectangle().fill(on ? Theme.select.opacity(0.28) : Theme.ground))
        .overlay(alignment: .bottom) { HLine(color: Theme.hair) }
        .contentShape(Rectangle())
        .onTapGesture { click(index) }
    }

    /// Click toggles a row; shift-click selects the range from the last clicked row.
    private func click(_ i: Int) {
        let list = rows
        guard list.indices.contains(i) else { return }
        if NSEvent.modifierFlags.contains(.shift), let a = anchor, list.indices.contains(a) {
            let want = m.selected.contains(list[a].key)
            for j in min(a, i)...max(a, i) { if want { m.selected.insert(list[j].key) } else { m.selected.remove(list[j].key) } }
        } else {
            let k = list[i].key
            if m.selected.contains(k) { m.selected.remove(k) } else { m.selected.insert(k) }
            anchor = i
        }
    }

    /// Drag over rows to select them, Finder style. Starting on a selected row deselects instead.
    private var dragSelect: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("rows"))
            .onChanged { v in
                let list = lines
                if drag == nil {
                    let first = Int(v.startLocation.y / rowHeight)
                    let selecting = !(list.indices.contains(first) && list[first].clipKey.map { m.selected.contains($0) } == true)
                    drag = DragState(start: v.startLocation, current: v.location, selecting: selecting, before: m.selected)
                }
                guard var d = drag else { return }
                d.current = v.location
                drag = d
                let a = max(0, Int(min(d.start.y, d.current.y) / rowHeight))
                let b = min(list.count - 1, Int(max(d.start.y, d.current.y) / rowHeight))
                var sel = d.before
                if a <= b { for j in a...b { guard let k = list[j].clipKey else { continue }; if d.selecting { sel.insert(k) } else { sel.remove(k) } } }
                m.selected = sel
            }
            .onEnded { _ in drag = nil }
    }

    @ViewBuilder private var marquee: some View {
        if let d = drag {
            let r = CGRect(x: min(d.start.x, d.current.x), y: min(d.start.y, d.current.y),
                           width: abs(d.current.x - d.start.x), height: abs(d.current.y - d.start.y))
            Rectangle().fill(Theme.select.opacity(0.15)).overlay(Rectangle().stroke(Theme.select, lineWidth: 1))
                .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                .allowsHitTesting(false)
        }
    }

    private func status(_ c: CardClip) -> String {
        if c.take == nil { return c.imported ? "IN LIBRARY · F2 STAMP" : "F2 STAMP ±1 s" }
        return c.imported ? "IN LIBRARY" : (m.fixTimecode ? "READY TO FIX" : "READY · NO FIX")
    }

    private func askDelete() {
        let chosen = m.clips.filter { m.selected.contains($0.key) }
        let notImported = chosen.filter { !$0.imported }.count
        let names = chosen.prefix(4).map(\.name).joined(separator: ", ") + (chosen.count > 4 ? " +\(chosen.count - 4) more" : "")
        confirm = ConfirmRequest(
            title: "DELETE \(chosen.count) FILE\(chosen.count == 1 ? "" : "S") FROM THE CARD?",
            message: names + "\n\nThis removes them from the SD card permanently. "
                + (notImported > 0 ? "\(notImported) of them have NOT been imported and will be lost." : "All of them are already in your library."),
            button: "DELETE") { m.deleteSelected() }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(m.importMessage)
                    Spacer()
                    Text("\(Int(m.importProgress * 100))%")
                }.font(.obel(12)).foregroundStyle(Theme.dim)
                ZStack(alignment: .leading) {
                    Rectangle().fill(Theme.unlit)
                    GeometryReader { g in Rectangle().fill(Theme.bone).frame(width: g.size.width * m.importProgress) }
                }.frame(height: 6)
            }
            Check(label: "FIX TIMECODE", on: $m.fixTimecode)
            HudButton(label: "DELETE \(m.selected.count)", color: Theme.orange, height: 44) { askDelete() }
                .disabled(m.importing || m.selected.isEmpty)
            HudButton(label: m.importing ? "COPYING…" : "COPY\(m.fixTimecode ? " + FIX" : "") \(m.selected.count) SELECTED", filled: true, height: 44) { m.startImport() }
                .disabled(m.importing || m.selected.isEmpty)
        }
        .padding(20)
    }
}

/// Square checkbox face (on, off, or mixed for "some selected").
struct Box: View {
    enum State { case on, off, mixed }
    let state: State
    var tint: Color = Theme.bone
    var body: some View {
        ZStack {
            Rectangle().fill(state == .on && tint != Theme.bone ? tint : .clear).frame(width: 14, height: 14)
            Rectangle().stroke(state == .off ? Theme.bone : tint, lineWidth: 1).frame(width: 14, height: 14)
            switch state {
            case .on: Rectangle().fill(tint == Theme.bone ? Theme.bone : Theme.ground).frame(width: tint == Theme.bone ? 8 : 6, height: tint == Theme.bone ? 8 : 6)
            case .mixed: Rectangle().fill(tint).frame(width: 8, height: 2)
            case .off: EmptyView()
            }
        }
        .frame(width: 14, height: 14)
    }
}


/// The card inside the F2, read over Bluetooth: names only (the link is far too slow for audio).
struct F2CardBrowser: View {
    @EnvironmentObject var m: AppModel
    private let cols: [CGFloat] = [240, 190, 120, 180]

    private var files: [F2CardEntry] { m.f2Entries.filter { !$0.isFolder }.reversed() }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    (Text("F2 OVER BLUETOOTH") + Text(" / \(files.count) FILES").foregroundStyle(Theme.dim))
                        .font(.obel(20, .bold)).tracking(2)
                    Text("NAMES ONLY · PUT THE CARD IN A CARD READER TO COPY + FIX")
                        .font(.obel(11)).foregroundStyle(Theme.dim)
                }
                Spacer()
                Text(m.f2ListState.isEmpty ? (m.f2ListedAt.map { "READ " + Self.time.string(from: $0) } ?? "") : m.f2ListState)
                    .font(.obel(11)).foregroundStyle(m.f2ListState.isEmpty ? Theme.dim : Theme.amber)
                HudButton(label: "REFRESH", color: Theme.mid, height: 34) { m.listF2Card() }
                    .disabled(m.menuBusy || m.recording)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            HLine()
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Text("FILE").frame(width: cols[0], alignment: .leading)
                    Text("TC · \(m.fps.rawValue) FPS").frame(width: cols[1], alignment: .leading)
                    Text("LENGTH").frame(width: cols[2], alignment: .leading)
                    Text("SOURCE").frame(width: cols[3], alignment: .leading)
                    Text("STATUS").frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.obel(11)).tracking(1.2).foregroundStyle(Theme.dim)
                .padding(.horizontal, 12).frame(height: 38).background(Rectangle().fill(Color(hex: 0x121210)))
                .overlay(alignment: .bottom) { HLine() }
                Scroll {
                    LazyVStack(spacing: 0) {
                        ForEach(files) { f in row(f) }
                        if files.isEmpty {
                            Text(m.menuBusy ? "READING THE CARD…" : (m.f2ListedAt == nil ? "PRESS REFRESH TO READ THE CARD" : "THE CARD IS EMPTY"))
                                .font(.obel(12)).foregroundStyle(Theme.dim)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                        }
                    }
                }
            }
            .overlay(Rectangle().stroke(Theme.line))
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .onAppear { if m.f2ListedAt == nil, !m.recording, !m.menuBusy { m.listF2Card() } }
    }

    private func row(_ f: F2CardEntry) -> some View {
        let base = (f.name as NSString).deletingPathExtension
        let take = m.logEntry(forF2File: f.name)
        let inLibrary = m.isImported(base)
        return HStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(base).foregroundStyle(inLibrary ? Theme.mid : Theme.bone)
                if !inLibrary { Text("NEW").font(.obel(9)).tracking(1.2).foregroundStyle(Theme.dim) }
            }.frame(width: cols[0], alignment: .leading)
            Text(take.map { Timecode.string(date: $0.start, fps: m.fps) } ?? "—")
                .foregroundStyle(take == nil ? Theme.dim : Theme.bone).frame(width: cols[1], alignment: .leading)
            Text(m.loggedLength(take)).foregroundStyle(take?.stop == nil ? Theme.dim : Theme.bone).frame(width: cols[2], alignment: .leading)
            Text(take?.accuracyLabel ?? "NO LOG").foregroundStyle(Theme.dim).frame(width: cols[3], alignment: .leading)
            Text(inLibrary ? "IN LIBRARY" : "NOT IMPORTED YET").font(.obel(11)).tracking(0.8)
                .foregroundStyle(inLibrary ? Theme.dim : Theme.amber)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.obel(13)).lineLimit(1)
        .padding(.horizontal, 12).frame(height: 36)
        .overlay(alignment: .bottom) { HLine(color: Theme.hair) }
    }

    static let time: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "HH:mm:ss"; return f }()
}
