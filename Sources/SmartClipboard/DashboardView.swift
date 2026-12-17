import SwiftUI
import ClipboardCore

struct DashboardView: View {
    @Bindable var state: DashboardState
    @FocusState private var gridFocused: Bool
    @FocusState private var searchFocused: Bool

    private static let cardWidth: CGFloat = 210
    private static let spacing: CGFloat = 14
    private static let inset: CGFloat = 22
    private static let topID = "grid-top"

    var body: some View {
        NavigationSplitView {
            DashboardSidebar(state: state)
                .navigationSplitViewColumnWidth(min: 210, ideal: 232, max: 300)
        } content: {
            Group {
                if state.sections.isEmpty { emptyState } else { grid }
            }
            // Search sits inside the grid column it filters. Toolbar search always docks at the
            // window's trailing edge, over the detail column, and spills across the divider when narrow.
            .safeAreaInset(edge: .top, spacing: 0) { searchBar }
            .navigationSplitViewColumnWidth(min: 460, ideal: 660)
        } detail: {
            ClipDetail(state: state)
                .navigationSplitViewColumnWidth(min: 300, ideal: 360, max: 480)
        }
        .navigationTitle(state.title)
        .navigationSubtitle(subtitle)
        .overlay(alignment: .bottom) { toast }
        .onChange(of: state.searchFocusRequest) { searchFocused = true }
        .onChange(of: state.session?.entries) { state.reconcileSelection() }
        .onAppear {
            state.reconcileSelection()
            gridFocused = true
        }
    }

    private var searchBar: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search clips, apps, or “image”", text: $state.query)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .onSubmit { gridFocused = true }
                .onKeyPress(.downArrow) {
                    gridFocused = true
                    return .handled
                }
                .onKeyPress(.escape) {
                    if state.query.isEmpty { gridFocused = true } else { state.query = "" }
                    return .handled
                }
                .accessibilityIdentifier("dashboard-search")
            if state.query.isEmpty {
                Text("⌘F").font(.system(size: 11, design: .monospaced)).foregroundStyle(.tertiary)
            } else {
                Button {
                    state.query = ""
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 14).padding(.vertical, 9)
        .glassEffect(.regular, in: .capsule)
        .overlay(Capsule().strokeBorder(searchFocused ? Color.gold.opacity(0.55) : .clear, lineWidth: 1))
        .animation(.snappy(duration: 0.15), value: searchFocused)
        .padding(.horizontal, Self.inset).padding(.top, 8).padding(.bottom, 4)
    }

    private var subtitle: String {
        let count = state.visible.count
        let clips = "\(count) \(count == 1 ? "clip" : "clips")"
        return state.query.isEmpty ? clips : "\(clips) matching “\(state.query)”"
    }

    private var grid: some View {
        GeometryReader { geometry in
            let columns = max(1, Int((geometry.size.width - Self.inset * 2 + Self.spacing) / (Self.cardWidth + Self.spacing)))
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.spacing, alignment: .top), count: columns),
                              alignment: .leading, spacing: Self.spacing) {
                        ForEach(state.sections) { section in
                            Section {
                                ForEach(section.clips) { clip in card(clip) }
                            } header: {
                                sectionHeader(section)
                            }
                        }
                    }
                    .padding(Self.inset)
                    .id(Self.topID)
                }
                .focusable()
                .focusEffectDisabled()
                .focused($gridFocused)
                // Scroll only for keyboard moves. Scrolling on every selection change also fired for
                // the automatic first selection and tucked the top row under the search bar.
                .onMoveCommand { direction in
                    state.moveSelection(direction)
                    guard let id = state.selectedID else { return }
                    withAnimation(.snappy(duration: 0.2)) { proxy.scrollTo(id) }
                }
                .onKeyPress(.return) {
                    guard let clip = state.selected else { return .ignored }
                    state.copy(clip)
                    return .handled
                }
                .onChange(of: state.filter) { proxy.scrollTo(Self.topID, anchor: .top) }
                .onChange(of: state.query) { proxy.scrollTo(Self.topID, anchor: .top) }
            }
            .onAppear { state.columns = columns }
            .onChange(of: columns) { _, value in state.columns = value }
        }
    }

    private func card(_ clip: ClipboardEntry) -> some View {
        ClipCard(clip: clip, selected: clip.id == state.selectedID)
            .id(clip.id)
            .onTapGesture(count: 2) { state.copy(clip) }
            .simultaneousGesture(TapGesture().onEnded {
                state.selectedID = clip.id
                gridFocused = true
            })
            .contextMenu {
                Button("Copy", systemImage: "doc.on.doc") { state.copy(clip) }
                Button(clip.isPinned ? "Unpin" : "Pin", systemImage: clip.isPinned ? "pin.slash" : "pin") { state.togglePin(clip) }
                    .disabled(!state.canChangePins)
                if let url = clip.linkURL {
                    Divider()
                    Button("Open Link", systemImage: "safari") { NSWorkspace.shared.open(url) }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(clip.isPinned ? "Pinned " : "")\(clip.kind) from \(clip.sourceName): \(clip.title)")
            .accessibilityAddTraits(clip.id == state.selectedID ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { state.selectedID = clip.id }
            .accessibilityAction(named: "Copy") { state.copy(clip) }
            .accessibilityIdentifier("card-\(clip.id)")
    }

    private func sectionHeader(_ section: ClipSection) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(section.title).font(.system(size: 17, weight: .semibold, design: .serif))
            Text("\(section.clips.count)").font(.system(size: 12, weight: .medium)).foregroundStyle(.tertiary)
            Spacer()
        }
        .padding(.top, section.id == state.sections.first?.id ? 0 : 16)
        .padding(.leading, 2)
    }

    @ViewBuilder private var emptyState: some View {
        if state.session == nil {
            ProgressView("Opening local history…")
        } else if !state.query.isEmpty {
            ContentUnavailableView.search(text: state.query)
        } else if state.entries.isEmpty {
            ContentUnavailableView {
                Label(state.popup.isRecording ? "Copy something. Find it here." : "Clipboard history is off", systemImage: "clipboard")
            } description: {
                Text("Text stays for 30 days and images for 7. Pin a clip to keep it.\nEverything is saved only on this Mac.")
            } actions: {
                if !state.popup.isRecording {
                    Button("Enable clipboard history") { state.popup.toggleRecording() }
                        .buttonStyle(.gold)
                        .controlSize(.large)
                        .disabled(state.session?.isClearing == true)
                }
            }
        } else if state.filter == .pinned {
            ContentUnavailableView("No pinned clips yet", systemImage: "pin",
                                   description: Text("Pin a clip here or in the popup to keep it past automatic cleanup."))
        } else {
            ContentUnavailableView("Nothing here yet", systemImage: "tray",
                                   description: Text("Clips like this show up as you copy them."))
        }
    }

    @ViewBuilder private var toast: some View {
        if let message = state.toast {
            HStack(spacing: 8) {
                Image(systemName: state.toastSymbol)
                    .foregroundStyle(state.toastSymbol.hasPrefix("checkmark") ? Color.gold : Color.orange)
                Text(message)
            }
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 18).padding(.vertical, 11)
            .glassEffect(.regular, in: .capsule)
            .padding(.bottom, 24)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - Sidebar

private struct DashboardSidebar: View {
    @Bindable var state: DashboardState

    var body: some View {
        List(selection: selection) {
            Section("Library") {
                row(.all, "All Clips", "square.grid.2x2")
                row(.pinned, "Pinned", "pin")
            }
            Section("Kinds") {
                row(.kind("Text"), "Text", "text.alignleft")
                row(.kind("Link"), "Links", "link")
                row(.kind("Image"), "Images", "photo")
            }
            if !state.sources.isEmpty {
                Section("Apps") {
                    ForEach(state.sources) { source in
                        Label { Text(source.name) } icon: { AppIconView(bundleID: source.bundleID, size: 16) }
                            .badge(source.count)
                            .tag(ClipFilter.source(bundleID: source.bundleID))
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) { HistoryStatusCard(state: state.popup) }
    }

    private var selection: Binding<ClipFilter?> {
        Binding(get: { state.filter }, set: { state.filter = $0 ?? .all })
    }

    private func row(_ filter: ClipFilter, _ title: String, _ symbol: String) -> some View {
        Label { Text(title) } icon: { Image(systemName: symbol).foregroundStyle(Color.gold) }
            .badge(state.count(filter))
            .tag(filter)
    }
}

private struct HistoryStatusCard: View {
    let state: PopupState

    var body: some View {
        let on = state.isRecording
        let count = state.session?.entries.count ?? 0
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Circle()
                    .fill(on ? Color.gold : Color.secondary.opacity(0.5))
                    .frame(width: 8, height: 8)
                    .shadow(color: on ? Color.gold.opacity(0.8) : .clear, radius: 3)
                Text(on ? "History on" : "History paused").font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 4)
                Button(on ? "Pause" : "Resume") { state.toggleRecording() }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .disabled(state.session == nil || state.session?.isClearing == true)
                    .accessibilityIdentifier("dashboard-history-toggle")
            }
            Text(state.errorMessage ?? "\(count) \(count == 1 ? "clip" : "clips") · saved only on this Mac")
                .font(.system(size: 11))
                .foregroundStyle(state.errorMessage == nil ? Color.secondary : Color.orange)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 10).padding(.bottom, 10)
    }
}

// MARK: - Cards

private struct ClipCard: View {
    let clip: ClipboardEntry
    let selected: Bool
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 0) {
            ClipThumbnail(clip: clip)
                .frame(maxWidth: .infinity)
                .frame(height: 124)
                .clipped()
            Divider().opacity(0.5)
            HStack(spacing: 6) {
                AppIconView(bundleID: clip.sourceBundleID, size: 14)
                Text(clip.sourceName).lineLimit(1)
                Spacer(minLength: 4)
                TimelineView(.periodic(from: .now, by: 60)) { timeline in
                    Text(ClipAge.text(clip.copiedAt, asOf: timeline.date)).lineLimit(1)
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .frame(height: 32)
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(.rect(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(selected ? Color.gold : Color.primary.opacity(hovering ? 0.16 : 0.08), lineWidth: selected ? 2 : 1)
        }
        .overlay(alignment: .topTrailing) {
            if clip.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.ink)
                    .frame(width: 20, height: 20)
                    .background(.goldLeaf, in: .circle)
                    .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                    .padding(8)
            }
        }
        .shadow(color: selected ? Color.gold.opacity(0.35) : .black.opacity(hovering ? 0.14 : 0.05),
                radius: selected || hovering ? 10 : 3, y: hovering ? 4 : 1)
        .scaleEffect(hovering ? 1.015 : 1)
        .animation(.snappy(duration: 0.18), value: hovering)
        .animation(.snappy(duration: 0.18), value: selected)
        .contentShape(.rect(cornerRadius: 14))
        .onHover { hovering = $0 }
    }
}

private struct ClipThumbnail: View {
    let clip: ClipboardEntry

    var body: some View {
        if let image = clip.image {
            Color.primary.opacity(0.04)
                .overlay { SavedImageView(url: image.previewURL, contentMode: .fill, maxPixelSize: 800) }
        } else if let url = clip.linkURL {
            LinkArt(url: url, compact: true)
        } else {
            Text(String(clip.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600)))
                .font(.system(size: 12.5))
                .lineSpacing(2)
                .foregroundStyle(.primary.opacity(0.85))
                .lineLimit(6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 12).padding(.top, 11)
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.72), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
        }
    }
}

/// A link has no favicon or page title yet (no network requests), so it gets a calm drawn treatment instead.
private struct LinkArt: View {
    let url: URL
    let compact: Bool

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [Color.blue.opacity(0.20), Color.cyan.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "globe")
                .font(.system(size: compact ? 78 : 120, weight: .thin))
                .foregroundStyle(Color.blue.opacity(0.13))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .offset(x: compact ? 18 : 26, y: compact ? -16 : -24)
            VStack(alignment: .leading, spacing: 3) {
                Text(url.displayHost)
                    .font(.system(size: compact ? 15 : 22, weight: .semibold))
                    .lineLimit(1)
                if !url.displayPath.isEmpty {
                    Text(url.displayPath)
                        .font(.system(size: compact ? 11 : 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .padding(compact ? 12 : 18)
        }
        .clipped()
    }
}

// MARK: - Detail

private struct ClipDetail: View {
    let state: DashboardState

    var body: some View {
        if let clip = state.selected {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Label(clip.kind, systemImage: clip.symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(Color.primary.opacity(0.06), in: .capsule)
                    hero(clip)
                    actions(clip)
                    info(clip)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            ContentUnavailableView("No clip selected", systemImage: "rectangle.on.rectangle",
                                   description: Text("Choose a clip to see it in full."))
        }
    }

    @ViewBuilder private func hero(_ clip: ClipboardEntry) -> some View {
        if let image = clip.image {
            SavedImageView(url: image.previewURL)
                .frame(maxWidth: .infinity, maxHeight: 380)
                .clipShape(.rect(cornerRadius: 12, style: .continuous))
                .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                .accessibilityLabel(clip.title)
        } else if let url = clip.linkURL {
            VStack(alignment: .leading, spacing: 10) {
                LinkArt(url: url, compact: false)
                    .frame(height: 170)
                    .clipShape(.rect(cornerRadius: 12, style: .continuous))
                Text(clip.text.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        } else {
            let limit = 30_000
            VStack(alignment: .leading, spacing: 8) {
                Text(String(clip.text.prefix(limit)))
                    .font(.system(size: 13))
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
                if clip.text.count > limit {
                    Text("Showing the first \(limit.formatted()) characters. Copy includes all of it.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func actions(_ clip: ClipboardEntry) -> some View {
        HStack(spacing: 10) {
            Button { state.copy(clip) } label: {
                Label("Copy", systemImage: "doc.on.doc").frame(maxWidth: .infinity)
            }
            .buttonStyle(.gold)
            .help("Copy to the clipboard (Return)")
            .accessibilityIdentifier("dashboard-copy")
            Button { state.togglePin(clip) } label: {
                Label(clip.isPinned ? "Unpin" : "Pin", systemImage: clip.isPinned ? "pin.slash" : "pin").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
            .disabled(!state.canChangePins)
            .help(clip.isPinned ? "Unpin. Normal cleanup rules apply again." : "Pin to keep it past automatic cleanup.")
            .accessibilityIdentifier("dashboard-pin")
            if let url = clip.linkURL {
                Button { NSWorkspace.shared.open(url) } label: {
                    Label("Open", systemImage: "safari").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .help("Open in your browser")
            }
        }
        .controlSize(.large)
    }

    private func info(_ clip: ClipboardEntry) -> some View {
        VStack(spacing: 0) {
            infoRow("Source") {
                HStack(spacing: 6) {
                    AppIconView(bundleID: clip.sourceBundleID, size: 16)
                    Text(clip.sourceName)
                }
            }
            Divider()
            infoRow("Copied") { Text(clip.copiedAt.formatted(date: .abbreviated, time: .shortened)) }
            Divider()
            infoRow("Size") { Text(size(of: clip)) }
            Divider()
            infoRow("Cleanup") {
                TimelineView(.periodic(from: .now, by: 60)) { timeline in Text(cleanup(of: clip, asOf: timeline.date)) }
            }
        }
        .padding(.horizontal, 14)
        .background(Color.primary.opacity(0.04), in: .rect(cornerRadius: 12, style: .continuous))
    }

    private func infoRow(_ label: String, @ViewBuilder value: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            value().multilineTextAlignment(.trailing)
        }
        .font(.system(size: 12))
        .padding(.vertical, 10)
    }

    private func size(of clip: ClipboardEntry) -> String {
        if let image = clip.image {
            let format = image.type == "public.tiff" ? "TIFF" : "PNG"
            let bytes = ByteCountFormatter.string(fromByteCount: Int64(image.byteCount), countStyle: .file)
            return "\(image.width) × \(image.height) · \(bytes) · \(format)"
        }
        let characters = clip.text.count
        let words = clip.text.split(whereSeparator: \.isWhitespace).count
        return "\(characters.formatted()) \(characters == 1 ? "character" : "characters") · \(words.formatted()) \(words == 1 ? "word" : "words")"
    }

    private func cleanup(of clip: ClipboardEntry, asOf now: Date) -> String {
        guard let expiresAt = clip.expiresAt else { return "Pinned. Kept until you unpin it." }
        let days = Int((expiresAt.timeIntervalSince(now) / 86_400).rounded(.up))
        return days <= 1 ? "Clears within a day" : "Clears in about \(days) days"
    }
}

// MARK: - Helpers

extension ClipboardEntry {
    /// The clip as a web link, only for clips already classified as links.
    var linkURL: URL? {
        guard kind == "Link" else { return nil }
        return URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

private extension URL {
    var displayHost: String {
        let host = host() ?? absoluteString
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    var displayPath: String {
        let path = path() == "/" ? "" : path()
        return path + (query().map { "?\($0)" } ?? "")
    }
}
