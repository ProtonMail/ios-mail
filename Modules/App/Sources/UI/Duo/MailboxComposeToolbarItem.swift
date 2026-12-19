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

/// Compose button for system toolbars. With `prefersPinnedPlacement` it sits at the top of the iPhone Duo
/// vertical bar (`topBarPinnedTrailing`, never moved into overflow); otherwise in the bottom bar as before.
struct MailboxComposeToolbarItem: ToolbarContent {
    let prefersPinnedPlacement: Bool
    let action: () -> Void

    var body: some ToolbarContent {
        if prefersPinnedPlacement {
            pinnedItem
        } else {
            ToolbarItem(placement: .bottomBar) {
                composeButton
            }
        }
    }

    @ToolbarContentBuilder
    private var pinnedItem: some ToolbarContent {
        if #available(iOS 27.0, *) {
            ToolbarItem(placement: .topBarPinnedTrailing) {
                composeButton
            }
        } else {
            ToolbarItem(placement: .topBarTrailing) {
                composeButton
            }
        }
    }

    private var composeButton: some View {
        Button(L10n.Mailbox.compose, image: DS.Icon.icPenSquare, action: action)
            .accessibilityIdentifier("mailbox.composeButton")
    }
}
