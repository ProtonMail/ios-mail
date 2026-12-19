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

import InboxSnapshotTesting
import ProtonUIFoundations
import SnapshotTesting
import SwiftUI
import Testing

@testable import ProtonMail

/// Snapshot of the split layout's empty detail column. Whole-screen snapshots of the demo layout aren't
/// stable: the sample dates render relative to today and the sidebar loads asynchronously. The column logic is
/// covered by `MailLayoutTests`, and the CI screenshots on the iPhone Duo simulator show the layout itself.
@MainActor
struct MailSplitLayoutSnapshotTests {
    @Test
    func emptyDetailColumn() {
        assertSnapshotsOnIPhoneX(of: MailDetailEmptyView())
    }
}
