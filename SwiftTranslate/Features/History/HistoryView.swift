import SwiftUI

/// Earlier translations. Arrow keys and Return or a click bring one back.
@available(macOS 26.0, *)
struct HistoryView: View {
    @Environment(AppState.self) private var state
    @State private var selection: HistoryEntry.ID?
    @State private var hovered: HistoryEntry.ID?
    private static let rowHeight: CGFloat = 46
    private static let maxHeight: CGFloat = 400

    private var entries: [HistoryEntry] { state.history.entries }

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Button(action: close) {
                    Label(L("history"), systemImage: "chevron.backward").foregroundStyle(.theme(Theme.inkMuted))
                }
                .accessibilityLabel(L("history.close"))
                Spacer()
                if !entries.isEmpty {
                    Button { state.history.clear() } label: {
                        Text(L("history.clear.all")).foregroundStyle(.theme(Theme.inkMuted))
                    }
                }
            }
            .buttonStyle(.accessoryBar)
            .frame(height: 28)
            if entries.isEmpty {
                ContentUnavailableView(L("history.empty"), systemImage: "clock")
                    .frame(height: 160)
            } else {
                list
            }
        }
        .onExitCommand(perform: close)
    }

    private var list: some View {
        List(entries, selection: $selection) { entry in
            HistoryRow(entry: entry, isSelected: selection == entry.id)
                .frame(height: Self.rowHeight)
                .contentShape(.rect)
                .onHover { isInside in
                    if isInside { hovered = entry.id } else if hovered == entry.id { hovered = nil }
                }
                .onTapGesture { open(entry) }
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { open(entry) }
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 6))
                .listRowBackground(
                    Theme.surfaceShape
                        .fill(.theme(selection == entry.id ? Theme.accent : Theme.surface))
                        .opacity(hovered == entry.id || selection == entry.id ? 1 : 0)
                        // Undoes the wider list below, so the row ends at the margin.
                        .padding(.horizontal, Theme.margin)
                )
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        // The list insets its rows; without this, their text would not line up with the header.
        .padding(.horizontal, -Theme.margin)
        .environment(\.defaultMinListRowHeight, Self.rowHeight)
        .frame(idealHeight: min(CGFloat(entries.count) * Self.rowHeight + 12, Self.maxHeight), maxHeight: .infinity)
        // Return on the selected row
        .contextMenu(forSelectionType: HistoryEntry.ID.self) { _ in } primaryAction: { ids in
            if let entry = entries.first(where: { ids.contains($0.id) }) { open(entry) }
        }
        .onAppear {
            selection = entries.first?.id
            AppDelegate.shared?.focusHistory()
        }
    }

    private func open(_ entry: HistoryEntry) {
        state.showHistoryEntry(entry)
        close()
    }

    private func close() {
        state.showsHistory = false
        AppDelegate.shared?.focusInput()
    }
}

@available(macOS 26.0, *)
private struct HistoryRow: View {
    let entry: HistoryEntry
    let isSelected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(Self.singleLine(entry.source))
                .foregroundStyle(.theme(isSelected ? Theme.onAccent : Theme.ink))
            Text(Self.singleLine(entry.translation))
                .foregroundStyle(.theme(isSelected ? Theme.onAccentMuted : Theme.inkMuted))
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(entry.source), \(entry.from.localizedName) → \(entry.to.localizedName), \(entry.translation)")
        .accessibilityHint(L("a11y.history.hint"))
    }

    private static func singleLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ")
    }
}
