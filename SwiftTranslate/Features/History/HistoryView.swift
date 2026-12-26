import SwiftUI

/// Earlier translations in the same two columns as the translator.
@available(macOS 26.0, *)
struct HistoryView: View {
    @Environment(AppState.self) private var state
    let onSelect: (HistoryEntry) -> Void
    let onClose: () -> Void
    private static let rowHeight: CGFloat = 44
    private static let maxHeight: CGFloat = 380

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: onClose) {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left").font(.system(size: 10, weight: .medium))
                        Text(L("history"))
                    }
                }
                .buttonStyle(QuietButtonStyle())
                .accessibilityLabel(L("history.close"))
                Spacer()
                if !state.history.entries.isEmpty {
                    Button(L("history.clear.all")) { state.history.clear() }
                        .buttonStyle(QuietButtonStyle())
                }
            }
            .padding(.horizontal, Theme.padding - 8)
            .frame(height: 42)
            Hairline()
            if state.history.entries.isEmpty {
                Text(L("history.empty"))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity)
                    .frame(height: 120)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(state.history.entries) { entry in
                            HistoryRow(entry: entry) { onSelect(entry) }
                                .frame(height: Self.rowHeight)
                        }
                    }
                }
                .scrollIndicators(.automatic)
                .frame(height: min(CGFloat(state.history.entries.count) * Self.rowHeight, Self.maxHeight))
            }
        }
    }
}

@available(macOS 26.0, *)
private struct HistoryRow: View {
    let entry: HistoryEntry
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                column(entry.source).foregroundStyle(Theme.muted)
                Theme.hairline.frame(width: Theme.dividerWidth)
                column(entry.translation)
            }
            .background(isHovered ? Theme.hover : .clear)
            .overlay(alignment: .bottom) { Hairline() }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel("\(entry.source), \(entry.from.localizedName) → \(entry.to.localizedName), \(entry.translation)")
        .accessibilityHint(L("a11y.history.hint"))
    }

    private func column(_ text: String) -> some View {
        Text(text.split(whereSeparator: \.isNewline).joined(separator: " "))
            .font(.system(size: 13))
            .lineLimit(1)
            .padding(.horizontal, Theme.padding)
            .frame(width: Theme.columnWidth, alignment: .leading)
            .frame(maxHeight: .infinity)
    }
}
