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

extension EnvironmentValues {
    /// `true` when the system may show this scene's navigation and toolbar items in a vertical bar
    /// (iPhone Duo, iOS 27.1 SDK). Derived from `toolbarVerticalEdge`, which is `nil` on hardware, size classes and
    /// orientations that never show a vertical bar. Items in a vertical bar need both a title and an icon.
    @Entry public var hasVerticalToolbar: Bool = false
}

extension View {
    /// Publishes `hasVerticalToolbar` to the subtree. Apply near the root of a scene and inside sheets,
    /// which get their own bars.
    public func detectsVerticalToolbar() -> some View {
        modifier(VerticalToolbarDetector())
    }

    /// Places a sheet at the trailing edge of the iPhone Duo inner display, where it gets a vertical bar.
    /// Apply to the sheet's content. Pass whether the *presenting* view has regular width: inside the sheet the
    /// size class describes the sheet itself. Ignored before iOS 27 and wherever the system doesn't support it.
    public func trailingSheetPlacement(isPresenterRegularWidth: Bool) -> some View {
        modifier(TrailingSheetPlacement(isEnabled: isPresenterRegularWidth))
    }
}

private struct VerticalToolbarDetector: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.modifier(VerticalToolbarEdgeReader())
        } else {
            content
        }
    }
}

@available(iOS 27.1, *)
private struct VerticalToolbarEdgeReader: ViewModifier {
    @Environment(\.toolbarVerticalEdge) private var toolbarVerticalEdge

    func body(content: Content) -> some View {
        content.environment(\.hasVerticalToolbar, toolbarVerticalEdge != nil)
    }
}

private struct TrailingSheetPlacement: ViewModifier {
    let isEnabled: Bool

    func body(content: Content) -> some View {
        if #available(iOS 27.0, *) {
            content.presentationPlacement(isEnabled ? .trailing : .automatic)
        } else {
            content
        }
    }
}
