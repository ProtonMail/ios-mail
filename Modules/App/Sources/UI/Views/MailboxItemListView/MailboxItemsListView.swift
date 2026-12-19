// Copyright (c) 2024 Proton Technologies AG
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

import Combine
import InboxCoreUI
import InboxDesignSystem
import ProtonUIFoundations
import SwiftUI
import proton_app_uniffi

struct MailboxItemsListView<EmptyView: View, ComposeButton: ToolbarContent, UnreadButton: ToolbarContent>: View {
    let config: MailboxItemsListViewConfiguration
    @ViewBuilder let emptyView: EmptyView
    @ObservedObject private(set) var selectionState: SelectionModeState
    private let mailUserSession: MailUserSession
    @Binding var emptyFolderBanner: EmptyFolderBanner?
    @State var isScrollingDisabled = false
    let mailbox: Mailbox?
    private let liquidComposeButton: (() -> ComposeButton)?
    private let liquidUnreadButton: (() -> UnreadButton)?

    // pull to refresh
    @State private var listPullOffset: CurrentValueSubject<CGFloat, Never> = .init(0.0)
    private var listPullOffsetPublisher: AnyPublisher<CGFloat, Never> {
        listPullOffset.eraseToAnyPublisher()
    }

    init(
        config: MailboxItemsListViewConfiguration,
        @ViewBuilder emptyView: () -> EmptyView,
        emptyFolderBanner: Binding<EmptyFolderBanner?>,
        mailUserSession: MailUserSession,
        mailbox: Mailbox?,
        liquidComposeButton: (() -> ComposeButton)?,
        liquidUnreadButton: (() -> UnreadButton)?
    ) {
        self.config = config
        self.emptyView = emptyView()
        self.selectionState = config.selectionState
        self.mailUserSession = mailUserSession
        _emptyFolderBanner = emptyFolderBanner
        self.mailbox = mailbox
        self.liquidComposeButton = liquidComposeButton
        self.liquidUnreadButton = liquidUnreadButton
    }

    var body: some View {
        if let mailbox {
            listView
                .animation(.none, value: selectionState.hasItems)
                .listActionsToolbar(
                    initialState: .initial(itemType: config.itemTypeForActionBar),
                    selectedIds: selectionState.selectedItems.map(\.id),
                    availableActions: .productionInstance,
                    mailUserSession: mailUserSession,
                    mailbox: mailbox,
                    liquidComposeButton: liquidComposeButton,
                    liquidUnreadButton: liquidUnreadButton
                )
                .modify { view in
                    if #unavailable(iOS 26) {
                        view.toolbar(selectionState.hasItems ? .visible : .hidden, for: .bottomBar)
                    }
                }
                .animation(.default, value: selectionState.hasItems)
                .environmentObject(mailbox)
        } else {
            listView
        }
    }

    private var listView: some View {
        PaginatedListView(
            dataSource: config.dataSource,
            headerView: { headerView },
            emptyListView: { emptyView },
            cellView: { index, item in
                cellView(index: index, item: item)
            },
            onScrollEvent: { event in
                switch event {
                case .onChangeOffset(let offset):
                    self.listPullOffset.send(offset)
                }
            },
            scrollAnchor: config.scrollAnchor
        )
        .scrollDisabled(isScrollingDisabled)
        .listStyle(.plain)
        .introspect(.list, on: SupportedIntrospectionPlatforms.list) { collectionView in
            guard
                config.listEventHandler != nil,
                (collectionView.refreshControl as? ProtonRefreshControl) == nil
            else { return }
            let protonRefreshControl = ProtonRefreshControl(listPullOffset: listPullOffsetPublisher) {
                await config.listEventHandler?.pullToRefresh?()
            }
            collectionView.refreshControl = protonRefreshControl
            protonRefreshControl.tintColor = .clear
        }
        .listScrollObservation(onEventAtTopChange: { newValue in
            config.listEventHandler?.listAtTop?(newValue)
        })
        .sensoryFeedback(trigger: selectionState.selectedItems) { oldValue, newValue in
            oldValue.count != newValue.count ? .selection : nil
        }
    }

    private var headerView: EmptyFolderBannerView? {
        guard let emptyFolderBanner, !config.dataSource.state.items.isEmpty else {
            return nil
        }

        return EmptyFolderBannerView(
            model: emptyFolderBanner,
            mailUserSession: mailUserSession,
            wrapper: .productionInstance()
        )
    }

    private func cellView(index: Int, item: MailboxItemCellUIModel) -> some View {
        VStack {
            SwipeableView(
                leftAction: config.swipeActions.left.swipeActionModel(for: item, locationSystemLabel: config.systemLabel),
                rightAction: config.swipeActions.right.swipeActionModel(for: item, locationSystemLabel: config.systemLabel),
                onLeftAction: {
                    config.cellEventHandler?.onSwipeAction?(config.swipeActions.left.swipeActionContext(for: item))
                },
                onRightAction: {
                    config.cellEventHandler?.onSwipeAction?(config.swipeActions.right.swipeActionContext(for: item))
                },
                isEnabled: areSwipeActionsEnabled,
                isScrollingDisabled: $isScrollingDisabled
            ) {
                MailboxItemCell(
                    uiModel: item,
                    isParentListSelectionEmpty: !selectionState.hasItems,
                    isSending: config.isOutboxLocation,
                    onEvent: { config.cellEventHandler?.onCellEvent($0, item) }
                )
                .accessibilityElementGroupedVoiceOver(value: voiceOverValue(for: item))
                .accessibilityIdentifier("\(MailboxListViewIdentifiers.listCell)\(index)")
            }
        }
        .listRowBackground(Color.clear)
        .listRowInsets(
            .init(top: DS.Spacing.tiny, leading: .zero, bottom: DS.Spacing.tiny, trailing: .zero)
        )
        .listRowSeparator(.hidden)
        .compositingGroup()
        .clipShape(
            .rect(
                topLeadingRadius: config.selectionState.hasItems ? 20 : 0,
                bottomLeadingRadius: config.selectionState.hasItems ? 20 : 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: 0
            )
        )
        .background(DS.Color.Background.norm)  // cell background color after clipping
    }

    private func voiceOverValue(for item: MailboxItemCellUIModel) -> String {
        let unread = item.isRead ? "" : L10n.Mailbox.VoiceOver.unread.string
        let expiration = item.expirationDate?.toExpirationDateUIModel?.text.string ?? ""
        let attachments =
            item.attachments.previewables.count > 0
            ? L10n.Mailbox.VoiceOver.attachments(count: item.attachments.previewables.count).string
            : ""
        let value: String = """
            \(unread)
            \(item.emails).
            \(item.subject).
            \(item.date.mailboxVoiceOverSupport()).
            \(expiration).
            \(item.snoozeDate ?? "").
            \(attachments)
            """
        return value
    }

    private var areSwipeActionsEnabled: Bool {
        selectionState.hasItems == false && config.isOutboxLocation == false
    }
}

private struct MailboxListViewIdentifiers {
    static let listCell = "mailbox.list.cell"
}

#Preview {
    @MainActor
    final class Model: ObservableObject {
        var currentPage = 0
        let pageSize = 20
        let subject: PassthroughSubject<PaginatedListUpdate<MailboxItemCellUIModel>, Never> = .init()

        lazy var dataSource = PaginatedListDataSource<MailboxItemCellUIModel>(
            fetchMore: { [weak self] isFirstPage in
                Task { await self?.nextPage(isFirstPage: isFirstPage) }
            }
        )

        private func nextPage(isFirstPage: Bool) async {
            try? await Task.sleep(for: .seconds(2))
            let items = MailboxItemCellUIModel.testData()
            let isLastPage = (currentPage + 1) * pageSize > items.count
            let range = currentPage * pageSize..<min(items.count, (currentPage + 1) * pageSize)
            let itemsToAppend = Array(items[range])
            subject.send(.init(isLastPage: isLastPage, value: .append(items: itemsToAppend)))
            currentPage += 1
        }
    }

    struct Container: View {
        @StateObject var model: Model

        init() {
            self._model = StateObject(wrappedValue: Model())
        }

        var body: some View {
            MailboxItemsListView<Text, MailboxLiquidComposeToolbarButton, MailboxLiquidUnreadToolbarButton>(
                config: makeConfiguration(),
                emptyView: { Text("MAILBOX IS EMPTY".notLocalized) },
                emptyFolderBanner: .constant(nil),
                mailUserSession: .dummy,
                mailbox: .dummy,
                liquidComposeButton: nil,
                liquidUnreadButton: nil
            )
            .task {
                model.dataSource.fetchInitialPage()
            }
        }

        func makeConfiguration() -> MailboxItemsListViewConfiguration {
            let selectionState = SelectionModeState()
            return .init(
                dataSource: model.dataSource,
                selectionState: selectionState,
                itemTypeForActionBar: .conversation,
                systemLabel: .inbox,
                swipeActions: .init(
                    left: .toggleRead,
                    right: .moveTo(.moveToSystemLabel(label: .trash, id: .init(value: 0)))
                )
            )
        }
    }
    return Container()
}

private extension AssignedSwipeAction {
    func swipeActionModel(for item: MailboxItemCellUIModel, locationSystemLabel: SystemLabel?) -> SwipeActionModel? {
        switch self {
        case .noAction:
            nil
        case .labelAs, .toggleStar, .toggleRead, .moveTo:
            SwipeActionModel(
                image: icon(isRead: item.isRead, isStarred: item.isStarred),
                color: color,
                isDesctructive: isDestructive(
                    locationSystemLabel: locationSystemLabel,
                    itemSystemLabel: item.location?.selectedMailbox.systemFolder
                )
            )
        }
    }

    func swipeActionContext(for item: MailboxItemCellUIModel) -> SwipeActionContext {
        .init(action: self, itemID: item.id, isItemRead: item.isRead, isItemStarred: item.isStarred)
    }
}

private extension AssignedSwipeAction {
    func isDestructive(locationSystemLabel: SystemLabel?, itemSystemLabel: SystemLabel?) -> Bool {
        guard case .moveTo(let location) = self else {
            return false
        }

        switch location {
        case .moveToSystemLabel(let targetSystemLabel, _):
            switch locationSystemLabel {
            case .allMail, .allSent, .allDrafts:
                return false
            case .almostAllMail:
                return [SystemLabel.spam, .trash].contains(targetSystemLabel)
            default:
                return targetSystemLabel != itemSystemLabel
            }
        case .moveToUnknownLabel:
            return false
        }
    }
}
