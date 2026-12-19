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
import ProtonUIFoundations
import SwiftUI

extension View {
    /// System-toolbar version of `MailboxTopBarView` for the iPhone Duo vertical bar: "Select all" becomes a
    /// labeled toolbar item and the "Include Trash/Spam" filter goes into the system overflow menu.
    func mailboxTopBarToolbarItems(
        state: MailboxTopBarState?,
        action: @escaping (MailboxTopBarAction) -> Void
    ) -> some View {
        modifier(MailboxTopBarToolbarItemsModifier(state: state, action: action))
    }
}

private struct MailboxTopBarToolbarItemsModifier: ViewModifier {
    let state: MailboxTopBarState?
    let action: (MailboxTopBarAction) -> Void

    func body(content: Content) -> some View {
        content
            .toolbar {
                if let selectAllState {
                    ToolbarItem(placement: .bottomBar) {
                        Button {
                            action(.selectAllTapped)
                        } label: {
                            Label {
                                Text(selectAllState.button.text)
                            } icon: {
                                Image(symbol: selectAllState.button.icon)
                            }
                        }
                        .disabled(selectAllState == .selectionLimitReached)
                    }
                }
            }
            .modify { view in
                if let isSpamTrashIncluded {
                    view.spamTrashOverflowItem(isSelected: isSpamTrashIncluded, toggle: { action(.spamTrashToggleTapped) })
                } else {
                    view
                }
            }
    }

    private var selectAllState: SelectAllState? {
        guard case .selectionMode(let selectAllState) = state else { return nil }
        return selectAllState
    }

    private var isSpamTrashIncluded: Bool? {
        guard case .includeSpamTrash(let isSelected) = state else { return nil }
        return isSelected
    }
}

private extension View {
    @ViewBuilder
    func spamTrashOverflowItem(isSelected: Bool, toggle: @escaping () -> Void) -> some View {
        let isOn = Binding(get: { isSelected }, set: { _ in toggle() })
        if #available(iOS 27.0, *) {
            toolbarOverflowMenu {
                Toggle(isOn: isOn) {
                    Label {
                        Text(L10n.Mailbox.includeTrashSpamToggleTitle)
                    } icon: {
                        Image(systemName: "trash")
                    }
                }
            }
        } else {
            toolbar {
                ToolbarItem(placement: .bottomBar) {
                    Toggle(isOn: isOn) {
                        Label {
                            Text(L10n.Mailbox.includeTrashSpamToggleTitle)
                        } icon: {
                            Image(systemName: "trash")
                        }
                    }
                }
            }
        }
    }
}
