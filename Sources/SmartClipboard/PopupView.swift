import SwiftUI
import ClipboardCore

struct PopupView: View {
    @Bindable var state: PopupState
    let onDismiss: () -> Void
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "bird.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.gold)
                Text("Raven").font(.system(size: 17, weight: .semibold, design: .serif))
                Spacer()
                Button { state.onOpenDashboard?() } label: {
                    Label("DASHBOARD", systemImage: "square.grid.2x2")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .tracking(1)
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(.primary.opacity(0.055), in: Capsule())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Open the dashboard (⌘D)")
                .accessibilityLabel("Open dashboard")
                .accessibilityIdentifier("open-dashboard")
                Button(action: onDismiss) { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .padding(6)
                    .accessibilityLabel("Close popup")
            }
            .padding(.horizontal, 20).padding(.top, 19).padding(.bottom, 17)

            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search your clipboard…", text: $state.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 16))
                    .focused($searchFocused)
                    .accessibilityIdentifier("clip-search")
                if !state.query.isEmpty {
                    Button { state.query = ""; searchFocused = true } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
                Text("⌃⌥V").font(.system(size: 12, design: .monospaced)).foregroundStyle(.tertiary)
            }
            .padding(13)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 11))
            .padding(.horizontal, 16)

            HStack {
                Text(state.query.isEmpty ? "YOUR CLIPS" : "\(state.filtered.count) RESULTS")
                    .font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(1.3)
                Spacer()
                Button { state.toggleRecording() } label: {
                    Label(state.isRecording ? "History on · Pause" : "History paused · Resume", systemImage: state.isRecording ? "pause.circle" : "play.circle")
                        .font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .disabled(state.session == nil || state.session?.isClearing == true)
                .accessibilityIdentifier("history-toggle")
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 21).padding(.top, 18).padding(.bottom, 8)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(Array(state.filtered.enumerated()), id: \.element.id) { index, clip in
                            if state.query.isEmpty && (index == 0 || state.filtered[index - 1].isPinned != clip.isPinned) {
                                Text(clip.isPinned ? "PINNED" : "RECENT")
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .tracking(1).foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 11).padding(.top, 7).padding(.bottom, 4)
                            }
                            clipRow(clip, index: index).id(clip.id)
                        }
                        if state.filtered.isEmpty { emptyState }
                    }
                    .padding(.horizontal, 10)
                }
                .scrollIndicators(.hidden)
                .onChange(of: state.selectedID) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
            .padding(.bottom, 8)

            Divider().opacity(0.5)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 14) {
                    hint("↑↓", "Browse")
                    hint("↵", "Paste")
                    hint("⌘P", "Preview")
                    hint("⌘D", "Dashboard")
                    Spacer()
                    hint("esc", "Close")
                }
                HStack {
                    Text(state.errorMessage ?? "Paste into \(state.returnAppName)")
                        .font(.system(size: 10))
                        .foregroundStyle(state.errorMessage == nil ? Color.secondary : Color.orange)
                        .lineLimit(2)
                    Spacer()
                    Button("Clear history…") { state.confirmsClear = true }
                        .buttonStyle(.plain).font(.system(size: 10))
                        .disabled(state.session?.entries.isEmpty != false || state.session?.isClearing == true)
                        .accessibilityIdentifier("clear-history")
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 13)
        }
        .frame(width: 504, height: 510)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.primary.opacity(0.10), lineWidth: 0.5))
        .overlay { if let preview = state.preview { previewView(preview) } }
        .overlay { if state.confirmsClear { clearConfirmation } }
        .overlay { if state.needsPastePermission { pastePermission } }
        .onChange(of: state.session?.entries) { _, _ in state.reconcileSelection() }
        .onAppear { searchFocused = true }
        .onChange(of: state.openGeneration) { _, _ in searchFocused = true }
    }

    private func clipRow(_ clip: ClipboardEntry, index: Int) -> some View {
        let selected = state.selectedID == clip.id
        return HStack(spacing: 0) {
            Button {
                state.selectedID = clip.id
                state.pasteSelected()
            } label: {
                HStack(spacing: 12) {
                    Group {
                        if let image = clip.image {
                            SavedImageView(url: image.thumbnailURL)
                        } else {
                            Image(systemName: clip.symbol)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(selected ? Color.gold : Color.secondary)
                        }
                    }
                    .frame(width: 34, height: 34)
                    .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(clip.title)
                            .font(.system(size: 12, weight: .medium, design: clip.kind == "Code" ? .monospaced : .default))
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            Text(clip.sourceName)
                            Text("·")
                            TimelineView(.periodic(from: .now, by: 60)) { timeline in
                                Text(ClipAge.text(clip.copiedAt, asOf: timeline.date))
                            }
                        }.font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 2)
                    if index < 9 {
                        Text("⌘\(index + 1)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.horizontal, 11).padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button("Preview") { state.selectedID = clip.id; state.showPreview() }
            }
            .accessibilityLabel("Paste clip \(index + 1): \(clip.title)")
            .accessibilityAddTraits(selected ? [.isSelected] : [])
            Button {
                Task { await state.session?.setPinned(!clip.isPinned, for: clip.id) }
            } label: {
                Image(systemName: clip.isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(clip.isPinned ? Color.gold : Color.secondary)
                    .frame(width: 30, height: 34)
            }
            .buttonStyle(.plain)
            .disabled(state.session?.isClearing == true || state.session?.isUpdatingPins == true || state.isPasting)
            .help(clip.isPinned ? "Unpin clip" : "Pin clip to keep it")
            .accessibilityLabel(clip.isPinned ? "Unpin clip" : "Pin clip")
            .accessibilityIdentifier("pin-\(clip.id)")
            .padding(.trailing, clip.image == nil ? 7 : 0)
            if clip.image != nil {
                Button {
                    state.selectedID = clip.id
                    state.showPreview()
                } label: {
                    Image(systemName: "eye")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 34)
                        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .padding(.trailing, 9)
                .help("Preview image (⌘P)")
                .accessibilityLabel("Preview image")
                .accessibilityIdentifier("preview-image-\(clip.id)")
            }
        }
        .background(selected ? Color.gold.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Color.gold.opacity(0.28) : .clear, lineWidth: 1))
    }


    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "clipboard").font(.system(size: 28)).foregroundStyle(.tertiary)
            Text(state.session == nil ? "Opening local history…" : !state.query.isEmpty ? "No matching clips." : state.isRecording ? "Copy something. Find it here." : "Your next copy starts here.")
                .font(.system(size: 16, weight: .semibold))
            Text(!state.query.isEmpty ? "Try a word, a source app, or image." : "Text stays for 30 days. Images stay for 7 days.\nPin a clip to keep it.\nSaved on this Mac. History is not yet encrypted.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if !state.isRecording && state.query.isEmpty {
                Button("Enable clipboard history") { state.toggleRecording() }
                    .buttonStyle(.gold)
                    .disabled(state.session == nil || state.session?.isClearing == true)
                Text("macOS may ask for clipboard access on your next copy.")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity).padding(.horizontal, 24).padding(.top, 38)
    }

    private func previewView(_ clip: ClipboardEntry) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button { state.preview = nil; searchFocused = true } label: { Label("Back", systemImage: "chevron.left") }
                    .buttonStyle(.plain)
                Spacer()
                Text("PREVIEW").font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(.secondary)
            }
            Text(clip.sourceName).font(.system(size: 13, weight: .semibold))
            if let image = clip.image {
                SavedImageView(url: image.previewURL)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel(clip.title)
                Text(clip.title).font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    Text(clip.text).font(.system(size: 14)).frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            }
            HStack {
                Text("Escape returns to the list").font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Button("Paste into \(state.returnAppName)") { state.pasteSelected() }
                    .buttonStyle(.gold)
            }
        }.padding(22).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    private var pastePermission: some View {
        VStack(spacing: 16) {
            Image(systemName: "keyboard").font(.system(size: 28)).foregroundStyle(Color.gold)
            Text("Allow pasting into other apps").font(.system(size: 19, weight: .semibold))
            Text("macOS needs Accessibility access so Raven can press Command–V when you choose a clip. History still works without it.")
                .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Set up paste access") { state.onRequestPasteAccess?() }
                .buttonStyle(.gold)
            Button("Not now") { state.needsPastePermission = false }.buttonStyle(.plain)
            Text("Enable Raven in System Settings → Privacy & Security → Accessibility. If it is already enabled but paste is blocked, remove its old entry and add this app again, then reopen Raven. It may still be listed as Smart Clipboard.")
                .font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.padding(35).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    private var clearConfirmation: some View {
        VStack(spacing: 16) {
            Image(systemName: "trash").font(.system(size: 28)).foregroundStyle(.orange)
            Text("Clear saved history?").font(.system(size: 20, weight: .semibold))
            Text("All saved clips, including pinned clips, will be removed and clipboard history will pause. Your current system clipboard stays unchanged.")
                .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack(spacing: 14) {
                Button("Cancel") { state.confirmsClear = false }.buttonStyle(.bordered)
                Button("Clear and pause", role: .destructive) { state.clearHistory() }.buttonStyle(.borderedProminent).tint(.red)
            }
        }.padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    private func hint(_ key: String, _ text: String) -> some View {
        HStack(spacing: 5) {
            Text(key).font(.system(size: 10, weight: .medium, design: .monospaced))
                .padding(.horizontal, 4).padding(.vertical, 2)
                .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 3))
            Text(text).font(.system(size: 10))
        }
        .foregroundStyle(.secondary)
    }
}
