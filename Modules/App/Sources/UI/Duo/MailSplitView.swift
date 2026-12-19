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

/// Three-column layout for regular width: sidebar (folders and labels) | mailbox list | conversation.
///
/// Only the detail column gets the vertical bar on iPhone Duo, so the detail column also carries the app-wide
/// actions (compose, search) next to the conversation actions. See `MailboxScreen.splitLayout`.
struct MailSplitView<Sidebar: View, Content: View, Detail: View>: View {
    @Binding var columnVisibility: NavigationSplitViewVisibility
    /// Whether the detail column shows a conversation (rather than the empty state).
    let hasDetail: Bool
    @ViewBuilder let sidebar: () -> Sidebar
    @ViewBuilder let content: () -> Content
    @ViewBuilder let detail: () -> Detail

    /// Narrowest width that shows all three columns side by side. Below it the split view shows the list and the
    /// conversation, with the sidebar one tap away (system sidebar button); otherwise NavigationSplitView would
    /// overlay the sidebar on top of the list and dim it. Overridable for screenshots with the
    /// `-DuoThreeColumnMinWidth <points>` launch argument.
    static var threeColumnMinWidth: CGFloat {
        let override = UserDefaults.standard.double(forKey: "DuoThreeColumnMinWidth")
        return override > 0 ? override : 900
    }

    /// Below this width (iPhone Duo inner display in portrait) list and conversation don't fit side by side, so
    /// an open conversation takes the whole width and the list sits behind the sidebar button.
    static var twoColumnMinWidth: CGFloat { 750 }

    static func visibility(width: CGFloat, hasDetail: Bool) -> NavigationSplitViewVisibility {
        if width >= threeColumnMinWidth {
            .all
        } else if width >= twoColumnMinWidth || !hasDetail {
            .doubleColumn
        } else {
            .detailOnly
        }
    }

    /// NavigationSplitView adjusts its own visibility right after launch and after a size change (rotation,
    /// fold/unfold), which can undo a value set in the same update. Set it now and once more after that settles.
    private func applyVisibility(width: CGFloat, hasDetail: Bool) {
        let visibility = Self.visibility(width: width, hasDetail: hasDetail)
        columnVisibility = visibility
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            if columnVisibility != visibility {
                columnVisibility = visibility
            }
        }
    }

    var body: some View {
        GeometryReader { proxy in
            NavigationSplitView(columnVisibility: $columnVisibility) {
                sidebar()
                    .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 300)
            } content: {
                content()
                    .navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 400)
            } detail: {
                NavigationStack {
                    detail()
                }
            }
            .navigationSplitViewStyle(.balanced)
            .tint(DS.Color.Icon.norm)
            .onChange(of: proxy.size.width, initial: true) { _, width in
                applyVisibility(width: width, hasDetail: hasDetail)
            }
            .onChange(of: hasDetail) { _, hasDetail in
                applyVisibility(width: proxy.size.width, hasDetail: hasDetail)
            }
        }
    }
}

/// Detail column content when no conversation is selected.
struct MailDetailEmptyView: View {
    var body: some View {
        VStack(spacing: DS.Spacing.large) {
            Image(systemName: "envelope.open")
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(DS.Color.Icon.weak)
            VStack(spacing: DS.Spacing.small) {
                Text(DuoL10n.emptyDetailTitle)
                    .font(.title3)
                    .fontWeight(.semibold)
                    .foregroundStyle(DS.Color.Text.norm)
                Text(DuoL10n.emptyDetailMessage)
                    .font(.subheadline)
                    .foregroundStyle(DS.Color.Text.weak)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(DS.Spacing.extraLarge)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DS.Color.Background.secondary)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("mailbox.split.emptyDetail")
    }
}

enum DuoL10n {
    static let emptyDetailTitle = LocalizedStringResource(
        "No conversation selected",
        comment: "Title shown in the right-hand column of the split mailbox layout when nothing is selected."
    )
    static let emptyDetailMessage = LocalizedStringResource(
        "Pick a conversation from the list to read it here.",
        comment: "Message shown in the right-hand column of the split mailbox layout when nothing is selected."
    )
    static let closeConversation = LocalizedStringResource(
        "Close",
        comment: "Toolbar button that closes the conversation shown in the right-hand column of the split mailbox layout."
    )
    static let selectAll = LocalizedStringResource(
        "Select all",
        comment: "Toolbar button that selects all mailbox items, shown in the vertical toolbar on iPhone Duo."
    )
    static let more = LocalizedStringResource(
        "More",
        comment: "Toolbar menu with more actions for the selected conversation or message."
    )
}
