// Copyright (c) 2026 Proton Technologies AG
//
// This file is part of Proton Mail.
//
// Proton Mail is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// Proton Mail is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with Proton Mail. If not, see https://www.gnu.org/licenses/.

import InboxDesignSystem
import SwiftUI

struct MailboxLiquidUnreadToolbarButton: ToolbarContent {
    let state: UnreadButtonState
    /// iPhone Duo vertical bar: items need an icon and a title, so the filter becomes a labeled icon with a badge.
    var prefersIconLabel: Bool = false
    let action: () -> Void

    var body: some ToolbarContent {
        if prefersIconLabel {
            iconLabelItemWithPriority
        } else {
            textButtonItem
        }
    }

    /// The unread filter is the mailbox's main bottom-bar control, so it overflows last.
    @ToolbarContentBuilder
    private var iconLabelItemWithPriority: some ToolbarContent {
        if #available(iOS 27.0, *) {
            iconLabelItem
                .visibilityPriority(.high)
        } else {
            iconLabelItem
        }
    }

    @ToolbarContentBuilder
    private var iconLabelItem: some ToolbarContent {
        ToolbarItem(placement: .bottomBar) {
            Button(action: action) {
                Label {
                    Text(L10n.Mailbox.unread)
                } icon: {
                    Image(systemName: state.isSelected ? "envelope.badge.fill" : "envelope.badge")
                }
            }
            .badge(unreadBadgeCount)
            .tint(state.isSelected ? DS.Color.InteractionBrand.norm : DS.Color.Icon.norm)
            .accessibilityValue(state.counterState.string)
        }
    }

    private var unreadBadgeCount: Int {
        switch state.counterState {
        case .known(let unreadCount):
            Int(clamping: unreadCount)
        case .unknown:
            0
        }
    }

    @ToolbarContentBuilder
    private var textButtonItem: some ToolbarContent {
        ToolbarItem(placement: .bottomBar) {
            Button(action: action) {
                HStack(spacing: DS.Spacing.compact) {
                    HStack(spacing: DS.Spacing.small) {
                        Text(L10n.Mailbox.unread)
                            .font(.body)
                            .fontWeight(.medium)
                        Text(state.counterState.string)
                            .fontWeight(.semibold)
                    }
                    if state.isSelected {
                        Image(symbol: .xmark)
                            .fontWeight(.heavy)
                            .font(.caption)
                    }
                }
            }
            .modify { view in
                if #available(iOS 26, *), state.isSelected {
                    view
                        .buttonStyle(.glassProminent)
                        .tint(DS.Color.InteractionBrand.norm)
                } else {
                    view
                }
            }
        }
    }
}

#Preview {
    @Previewable @State var isSelected = false

    NavigationStack {
        Color.clear
            .toolbar {
                MailboxLiquidUnreadToolbarButton(
                    state: .init(
                        isSelected: isSelected,
                        counterState: .known(unreadCount: 100)
                    ),
                    action: { isSelected.toggle() }
                )
            }
            .animation(.default, value: isSelected)
    }
}
