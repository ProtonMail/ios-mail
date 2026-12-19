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

import SwiftUI

/// How the mailbox is laid out. `.stack` is the phone UI (slide-out sidebar, conversations pushed on a
/// navigation stack). `.split` is the three-column `NavigationSplitView` used on regular width: the iPhone Duo
/// inner display, iPad, and large windows.
enum MailLayout: Equatable {
    case stack
    case split

    init(horizontalSizeClass: UserInterfaceSizeClass?) {
        self = horizontalSizeClass == .regular ? .split : .stack
    }
}

extension EnvironmentValues {
    /// Layout of the enclosing mailbox screen.
    @Entry var mailLayout: MailLayout = .stack
    /// Set in the split layout: closes the conversation shown in the detail column. `nil` in the stack layout,
    /// where the back button pops the navigation stack.
    @Entry var closeConversationDetail: (() -> Void)? = nil
}

extension MailboxDetailDestination {
    func seed(selectedMailbox: SelectedMailbox) -> ConversationDetailSeed {
        switch self {
        case .mailboxItem(let item):
            .mailboxItem(item: item, selectedMailbox: selectedMailbox)
        case .messageSeed(let seed):
            .pushNotification(seed)
        }
    }
}
