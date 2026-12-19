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
import Testing
import proton_app_uniffi

@testable import ProtonMail

@MainActor
struct MailLayoutTests {
    @Test
    func regularWidthUsesSplitLayout() {
        #expect(MailLayout(horizontalSizeClass: .regular) == .split)
        #expect(MailLayout(horizontalSizeClass: .compact) == .stack)
        #expect(MailLayout(horizontalSizeClass: nil) == .stack)
    }

    @Test
    func splitColumnsFollowAvailableWidth() {
        typealias Split = MailSplitView<EmptyView, EmptyView, EmptyView>
        #expect(Split.visibility(width: 1180, hasDetail: false) == .all)
        #expect(Split.visibility(width: 951, hasDetail: true) == .all)
        #expect(Split.visibility(width: 800, hasDetail: true) == .doubleColumn)
        #expect(Split.visibility(width: 669, hasDetail: true) == .detailOnly)
        #expect(Split.visibility(width: 669, hasDetail: false) == .doubleColumn)
    }

    @Test
    func scrollAnchorTracksTopVisibleRow() {
        let anchor = ListScrollAnchor<Int>()
        #expect(anchor.topVisibleID == nil)

        anchor.rowAppeared(id: 30, index: 3)
        anchor.rowAppeared(id: 40, index: 4)
        anchor.rowAppeared(id: 20, index: 2)
        #expect(anchor.topVisibleID == 20)

        anchor.rowDisappeared(id: 20)
        #expect(anchor.topVisibleID == 30)
    }

    @Test
    func scrollAnchorKeepsLastTopWhenListIsTornDown() {
        let anchor = ListScrollAnchor<Int>()
        anchor.rowAppeared(id: 7, index: 7)
        anchor.rowAppeared(id: 8, index: 8)

        // Rebuilding the list for the other layout makes every row disappear first.
        anchor.rowDisappeared(id: 8)
        anchor.rowDisappeared(id: 7)

        #expect(anchor.topVisibleID == 7)
    }

    @Test
    func detailDestinationMapsToConversationSeed() {
        let item = MailboxItemCellUIModel.testData()[0]
        let destination = MailboxDetailDestination.mailboxItem(item)

        var path = NavigationPath()
        destination.append(to: &path)
        #expect(path.count == 1)

        guard case .mailboxItem(let mappedItem, let mailbox) = destination.seed(selectedMailbox: .inbox) else {
            Issue.record("Expected a mailbox item seed")
            return
        }
        #expect(mappedItem.id == item.id)
        #expect(mailbox == .inbox)
    }
}
