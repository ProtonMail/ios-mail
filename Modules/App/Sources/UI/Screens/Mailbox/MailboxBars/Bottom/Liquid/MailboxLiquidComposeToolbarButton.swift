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

struct MailboxLiquidComposeToolbarButton: ToolbarContent {
    /// Hidden in the split layout, where compose lives in the detail column's toolbar.
    var isHidden: Bool = false
    /// On iPhone Duo the button goes to the top of the vertical bar instead of the bottom bar.
    var prefersPinnedPlacement: Bool = false
    let action: () -> Void

    var body: some ToolbarContent {
        if !isHidden {
            MailboxComposeToolbarItem(prefersPinnedPlacement: prefersPinnedPlacement, action: action)
        }
    }
}
