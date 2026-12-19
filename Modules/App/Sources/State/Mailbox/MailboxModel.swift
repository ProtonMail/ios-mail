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

import AccountManager
@preconcurrency import Combine
import Foundation
import InboxCore
import InboxCoreUI
import InboxIAP
import ProtonCoreUtilities
import ProtonUIFoundations
import SwiftUI
import proton_app_uniffi

import struct StoreKit.RequestReviewAction
import class UIKit.UIImage

/// Source of truth for the Mailbox view showing mailbox items (conversations or messages).
@MainActor
final class MailboxModel: ObservableObject {
    @Published var state: State = .init()
    @Published var toast: Toast?
    @Published var emptyFolderBanner: EmptyFolderBanner?
    let selectionMode: SelectionMode = .init()
    @Published var selectedMailbox: SelectedMailbox
    /// `.split` while the mailbox is shown inside `MailSplitView` (regular width: iPhone Duo inner display, iPad).
    @Published private(set) var layout: MailLayout = .stack

    let mailSettingsLiveQuery: MailSettingLiveQuerying
    @ObservedObject private var appRoute: AppRouteState
    @Published private(set) var mailbox: Mailbox?
    let draftPresenter: DraftPresenter
    let loadingBarPresenter = LoadingBarPresenter()
    let goToNextConversationNotifier = GoToNextPageNotifier()
    /// Top row of the mailbox list, restored when the list is rebuilt for the other layout.
    let listScrollAnchor = ListScrollAnchor<ID>()
    private let ratingBooster: RatingBooster

    private var messageScroller: MessageScroller?
    private var conversationScroller: ConversationScroller?
    lazy var paginatedDataSource = PaginatedListDataSource<MailboxItemCellUIModel>(
        fetchMore: { [weak self] isFirstPage in self?.fetchNextPage(isFirstPage: isFirstPage) }
    )
    private var unreadCountLiveQuery: UnreadItemsCountLiveQuery?

    private let scrollerUpdates = ScrollerUpdatesAsync()

    let dependencies: Dependencies
    private lazy var starActionPerformer = StarActionPerformer(mailUserSession: dependencies.appContext.userSession)
    private var swipeActionsHandler: SwipeActionsHandler?
    private var cancellables = Set<AnyCancellable>()

    @NestedObservableObject var accountManagerCoordinator: AccountManagerCoordinator

    var viewMode: ViewMode {
        mailbox?.viewMode() ?? .conversations
    }

    var unreadFilter: ReadFilter {
        state.barsState.unreadButtonState.isSelected ? .unread : .all
    }

    var isOutbox: Bool {
        selectedMailbox.systemFolder == .outbox
    }

    private var messagesShouldDisplaySenderEmail: Bool {
        let systemFolder = selectedMailbox.systemFolder
        return ![SystemLabel.drafts, .allDrafts, .sent, .allSent, .scheduled]
            .contains(systemFolder)
    }

    private var itemsShouldShowLocation: Bool {
        let systemFolder = selectedMailbox.systemFolder
        let mailboxOfSpecificSystemFolder = [SystemLabel.allMail, .almostAllMail, .starred].contains(systemFolder)
        return mailboxOfSpecificSystemFolder || selectedMailbox.isCustomLabel
    }

    static let estimatedBackNavigationDuration = Duration.seconds(0.25)

    init(
        mailSettingsLiveQuery: MailSettingLiveQuerying,
        userSession: MailUserSession,
        appRoute: AppRouteState,
        draftPresenter: DraftPresenter,
        dependencies: Dependencies = .init()
    ) {
        AppLogger.log(message: "MailboxModel init", category: .mailbox)
        self.mailSettingsLiveQuery = mailSettingsLiveQuery
        self.appRoute = appRoute
        self.draftPresenter = draftPresenter
        self.selectedMailbox = appRoute.route.selectedMailbox!
        self.dependencies = dependencies

        self.accountManagerCoordinator = AccountManagerCoordinator(
            appContext: dependencies.appContext.mailSession,
            accountAuthCoordinator: dependencies.appContext.accountAuthCoordinator
        )

        ratingBooster = .init(userSession: userSession)

        setUpBindings()
    }

    deinit {
        AppLogger.log(message: "MailboxModel deinit", category: .mailbox)
    }

    func onLoad() {
        Task {
            await updateMailboxAndScroller()
            await prepareSwipeActions()
        }
    }
}

// MARK: Bindings

extension MailboxModel {
    private func setUpBindings() {
        appRoute.$route
            .sink { [weak self] route in
                guard let self else { return }

                switch route {
                case .mailbox(selectedMailbox: let newSelectedMailbox):
                    guard newSelectedMailbox != selectedMailbox else {
                        return
                    }

                    Task {
                        self.selectionMode.selectionModifier.exitSelectionMode()
                        self.selectedMailbox = newSelectedMailbox
                        await self.updateMailboxAndScroller()
                        await self.prepareSwipeActions()
                    }
                case .mailboxOpenMessage(seed: let openedItem):
                    state.isSearchPresented = false
                    replaceCurrentNavigationPath(with: openedItem)
                case .composer(let fromShareExtension):
                    state.isSearchPresented = false

                    if fromShareExtension {
                        openDraftForShareExtension()
                    } else {
                        createDraft()
                    }
                case .mailto(let mailtoURL):
                    createDraft(with: mailtoURL)
                case .search:
                    state.isSearchPresented = true
                }
            }
            .store(in: &cancellables)

        Publishers.Merge(
            mailSettingsLiveQuery.settingHasChanged(keyPath: \.swipeLeft),
            mailSettingsLiveQuery.settingHasChanged(keyPath: \.swipeRight)
        )
        .sink { [weak self] _ in
            Task {
                await self?.prepareSwipeActions()
            }
        }
        .store(in: &cancellables)

        mailSettingsLiveQuery
            .viewModeHasChanged
            .sink { [weak self] _ in
                Task {
                    guard let self else { return }
                    AppLogger.log(message: "viewMode has changed", category: .mailbox)
                    await self.updateMailboxAndScroller()
                }
            }
            .store(in: &cancellables)

        mailSettingsLiveQuery
            .settingHasChanged(keyPath: \.confirmLink, dropFirst: false)
            .sink { [weak self] confirmLink in
                self?.state.confirmLink = confirmLink
            }
            .store(in: &cancellables)

        mailSettingsLiveQuery
            .settingHasChanged(keyPath: \.nextMessageOnMove, dropFirst: false)
            .sink { [weak self] value in
                self?.state.nextMessageOnMove = value
            }
            .store(in: &cancellables)

        observeSelectionChanges()
        exitSelectAllModeWhenNewItemsAreFetched()
    }

    private func observeScrollerUpdates(viewMode: ViewMode) async {
        switch viewMode {
        case .conversations:
            await scrollerUpdates.observe(\.conversationStream) { [weak self] update in
                await self?.handleConversationScroller(update: update)
            }
        case .messages:
            await scrollerUpdates.observe(\.messageStream) { [weak self] update in
                await self?.handleMessageScroller(update: update)
            }
        }
    }

    private func replaceCurrentNavigationPath(with openedItem: MailboxMessageSeed) {
        Task {
            guard layout == .stack else {
                state.openedDetail = .messageSeed(openedItem)
                return
            }

            if !state.navigationPath.isEmpty {
                state.navigationPath.removeLast(state.navigationPath.count)
                try await Task.sleep(for: Self.estimatedBackNavigationDuration)
            }

            state.openedDetail = .messageSeed(openedItem)
            state.navigationPath.append(openedItem)
        }
    }

    private func observeSelectionChanges() {
        Publishers.CombineLatest(
            selectionMode.selectionState.$selectedItems.removeDuplicates(),
            selectionMode.selectionState.$isSelectAllEnabled.removeDuplicates()
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in
            self?.onSelectedItemsChange()
        }
        .store(in: &cancellables)
    }

    private func onSelectedItemsChange() {
        state.barsState.visibilityMode = selectionMode.selectionState.hasItems ? .selectionMode : .regular
        state.barsState.selectAll = selectAllState
        updateMailboxTitle()
        updateSelectionStateInDataSource()
    }

    private func updateSelectionStateInDataSource() {
        let selectedIds = Set(selectionMode.selectionState.selectedItems.map(\.id))
        let items = paginatedDataSource.state.items

        for index in items.indices {
            let isCurrentlySelected = items[index].isSelected
            let shouldBeSelected = selectedIds.contains(items[index].id)

            if isCurrentlySelected != shouldBeSelected {
                items[index].isSelected = shouldBeSelected
            }
        }
    }

    private func exitSelectAllModeWhenNewItemsAreFetched() {
        paginatedDataSource.$state
            .map { Set($0.items.map(\.id)) }
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.selectionMode.selectionModifier.exitSelectAllMode()
            }
            .store(in: &cancellables)
    }
}

// MARK: Private

extension MailboxModel {
    private func updateMailboxTitle() {
        state.mailboxTitle =
            selectionMode.selectionState.hasItems
            ? selectionMode.selectionState.title
            : selectedMailbox.name
    }

    private func updateMailboxAndScroller() async {
        guard let userSession = dependencies.appContext.sessionState.userSession else { return }
        do {
            updateMailboxTitle()
            unreadCountLiveQuery = nil

            // These disconnects will prevent unrequested scroller callbacks
            // for the previous state. Call them before the Mailbox constructor.
            messageScroller?.watchHandle().disconnect()
            messageScroller?.terminate()
            conversationScroller?.watchHandle().disconnect()
            conversationScroller?.terminate()

            paginatedDataSource.resetToInitialState()
            state.barsState = .init()

            let mailbox =
                selectedMailbox.isInbox
                ? try newInboxMailbox(ctx: userSession).get()
                : try newMailbox(ctx: userSession, labelId: selectedMailbox.localId).get()
            self.mailbox = mailbox
            swipeActionsHandler = .init(userSession: userSession, mailbox: mailbox)
            emptyFolderBanner = await emptyFolderBanner(mailbox: mailbox)

            await observeScrollerUpdates(viewMode: mailbox.viewMode())
            if mailbox.viewMode() == .messages {
                messageScroller = try await scrollMessagesForLabel(
                    mailbox: mailbox,
                    callback: MessageScrollerLiveQueryCallbackWrapper { [weak self] update in
                        self?.scrollerUpdates.enqueueUpdate(update)
                    }
                )
                .get()
            } else {
                conversationScroller = try await scrollConversationsForLabel(
                    mailbox: mailbox,
                    callback: ConversationScrollerLiveQueryCallbackWrapper { [weak self] update in
                        self?.scrollerUpdates.enqueueUpdate(update)
                    }
                )
                .get()
            }
            paginatedDataSource.fetchInitialPage()

            unreadCountLiveQuery = UnreadItemsCountLiveQuery(mailbox: mailbox) { [weak self] unreadCount in
                AppLogger.log(message: "unread count callback: \(unreadCount)", category: .mailbox)
                await MainActor.run {
                    self?.state.barsState.unreadButtonState.counterState = .known(unreadCount: unreadCount)
                }
            }
            await unreadCountLiveQuery?.setUpLiveQuery()
            try await setUpSpamTrashToggleVisibility()
        } catch {
            AppLogger.log(error: error, category: .mailbox)
            toast = .error(message: L10n.Mailbox.Error.mailboxErrorMessage.string, duration: .long)
        }
    }

    private func setUpSpamTrashToggleVisibility() async throws {
        let supportsIncludeFilter: Bool
        switch viewMode {
        case .messages:
            supportsIncludeFilter = try await messageScroller?.supportsIncludeFilter().get() ?? false
        case .conversations:
            supportsIncludeFilter = try await conversationScroller?.supportsIncludeFilter().get() ?? false
        }

        let spamTrashToggleState: SpamTrashToggleState
        if supportsIncludeFilter {
            spamTrashToggleState = .visible(isSelected: state.barsState.spamTrashToggleState.isSelected)
        } else {
            spamTrashToggleState = .hidden
        }
        state.barsState.spamTrashToggleState = spamTrashToggleState
    }

    private func conversationScrollerHasMore() async -> Bool {
        guard let conversationScroller else { return false }
        switch await conversationScroller.hasMore() {
        case .ok(let value):
            return value
        case .error(let error):
            AppLogger.log(message: "Error calling hasMore: \(error)", category: .mailbox, isError: true)
            return false
        }
    }

    private func messageScrollerHasMore() async -> Bool {
        guard let messageScroller else { return false }
        switch await messageScroller.hasMore() {
        case .ok(let value):
            return value
        case .error(let error):
            AppLogger.log(message: "Error calling hasMore: \(error)", category: .mailbox, isError: true)
            return false
        }
    }

    private func handleConversationScroller(update: ConversationScrollerUpdate) async {
        switch update {
        case .list(let listUpdate):
            await handleConversationsList(update: listUpdate)
        case .status(let statusUpdate):
            AppLogger.log(message: "Conversation LoadingBar \(statusUpdate)", category: .mailbox)
            switch statusUpdate {
            case .fetchNewStart:
                loadingBarPresenter.show()
            case .fetchNewEnd:
                loadingBarPresenter.hide()
            }
        case .error(let error):
            AppLogger.log(error: error, category: .mailbox)
            showScrollerErrorIfNotNetwork(error: error)
            let isLastPage = await !conversationScrollerHasMore()
            paginatedDataSource.handle(update: .init(isLastPage: isLastPage, value: .error(error), completion: nil))
        case .categoryViewChanged:
            break
        }
    }

    private func handleConversationsList(update: ConversationScrollerListUpdate) async {
        let updateType: PaginatedListUpdateType<MailboxItemCellUIModel>
        let isLastPage = await !conversationScrollerHasMore()
        var completion: (() -> Void)? = nil
        switch update {
        case .none:
            updateType = .none
        case .append(_, let conversations):
            let items = await mailboxItems(conversations: conversations)
            updateType = .append(items: items)
        case .replaceRange(_, let from, let to, let conversations):
            let items = await mailboxItems(conversations: conversations)
            updateType = .replaceRange(from: Int(from), to: Int(to), items: items)
            completion = { [weak self] in self?.updateSelectedItemsAfterDestructiveUpdate() }
        case .replaceFrom(_, let index, let conversations):
            let items = await mailboxItems(conversations: conversations)
            updateType = .replaceFrom(index: Int(index), items: items)
            completion = { [weak self] in self?.updateSelectedItemsAfterDestructiveUpdate() }
        case .replaceBefore(_, let index, let conversations):
            let items = await mailboxItems(conversations: conversations)
            updateType = .replaceBefore(index: Int(index), items: items)
            completion = { [weak self] in self?.updateSelectedItemsAfterDestructiveUpdate() }
        }
        paginatedDataSource.handle(update: .init(isLastPage: isLastPage, value: updateType, completion: completion))
    }

    private func handleMessageScroller(update: MessageScrollerUpdate) async {
        switch update {
        case .list(let listUpdate):
            await handleMessagesList(update: listUpdate)
        case .status(let statusUpdate):
            AppLogger.log(message: "Message LoadingBar \(statusUpdate)", category: .mailbox)
            switch statusUpdate {
            case .fetchNewStart:
                loadingBarPresenter.show()
            case .fetchNewEnd:
                loadingBarPresenter.hide()
            }
        case .error(let error):
            AppLogger.log(error: error, category: .mailbox)
            showScrollerErrorIfNotNetwork(error: error)
            let isLastPage = await !messageScrollerHasMore()
            paginatedDataSource.handle(update: .init(isLastPage: isLastPage, value: .error(error), completion: nil))
        case .categoryViewChanged:
            break
        }
    }

    private func handleMessagesList(update: MessageScrollerListUpdate) async {
        let updateType: PaginatedListUpdateType<MailboxItemCellUIModel>
        let isLastPage = await !messageScrollerHasMore()
        var completion: (() -> Void)? = nil
        switch update {
        case .none:
            updateType = .none
        case .append(_, let messages):
            let items = await mailboxItems(messages: messages)
            updateType = .append(items: items)
        case .replaceRange(_, let from, let to, let messages):
            let items = await mailboxItems(messages: messages)
            updateType = .replaceRange(from: Int(from), to: Int(to), items: items)
            completion = { [weak self] in self?.updateSelectedItemsAfterDestructiveUpdate() }
        case .replaceFrom(_, let index, let messages):
            let items = await mailboxItems(messages: messages)
            updateType = .replaceFrom(index: Int(index), items: items)
            completion = { [weak self] in self?.updateSelectedItemsAfterDestructiveUpdate() }
        case .replaceBefore(_, let index, let messages):
            let items = await mailboxItems(messages: messages)
            updateType = .replaceBefore(index: Int(index), items: items)
            completion = { [weak self] in self?.updateSelectedItemsAfterDestructiveUpdate() }
        }
        paginatedDataSource.handle(update: .init(isLastPage: isLastPage, value: updateType, completion: completion))
    }

    /// Ensures `selectedMailbox` points to the correct system mailbox
    /// based on the current **Include Spam/Trash** toggle.
    ///
    /// Although the `Mailbox`'s `labelId` is now constant, the underlying mailbox it
    /// represents can still differ depending on whether spam and trash are included.
    /// When this toggle changes, we determine the appropriate system label and labelId
    /// (`.allMail` or `.almostAllMail`) and update the selection accordingly.
    private func updateSelectedMailboxIfNeeded() async {
        guard
            let systemFolder = selectedMailbox.systemFolder,
            [SystemLabel.allMail, .almostAllMail].contains(systemFolder),
            case let systemLabel = state.barsState.spamTrashToggleState.systemLabel,
            let userSession = dependencies.appContext.sessionState.userSession,
            let labelId = try? await resolveSystemLabelId(ctx: userSession, label: systemLabel).get()
        else {
            return
        }

        selectedMailbox = .systemFolder(labelId: labelId, systemFolder: systemLabel)
    }

    // TODO: Remove once the SDK does not return network as a possible MailScrollerError
    private func showScrollerErrorIfNotNetwork(error: MailScrollerError) {
        if case .other(.network) = error { return }
        toast = .error(message: L10n.Mailbox.Error.issuesLoadingMailboxContent.string, duration: .medium)
    }

    private func updateSelectedItemsAfterDestructiveUpdate() {
        selectionMode.selectionModifier.refreshSelectedItemsStatus(newMailboxItems: paginatedDataSource.state.items)
    }

    private func emptyFolderBanner(mailbox: Mailbox) async -> EmptyFolderBanner? {
        let userSession = dependencies.appContext.userSession
        let labelID: ID = mailbox.labelId()

        guard let banner = try? await getAutoDeleteBanner(session: userSession, labelId: labelID).get() else {
            return nil
        }

        return .init(folder: .init(labelID: labelID, type: banner.folder), userState: banner.state)
    }

    private func prepareSwipeActions() async {
        guard let userSession = dependencies.appContext.sessionState.userSession else { return }

        switch await assignedSwipeActions(currentFolder: selectedMailbox.localId, session: userSession) {
        case .ok(let actions):
            state.swipeActions = actions
        case .error(let error):
            AppLogger.log(error: error, category: .mailbox)
        }
    }

    private func fetchNextPage(isFirstPage: Bool) {
        AppLogger.log(message: "\(viewMode) fetchMore: isFirstPage \(isFirstPage)", category: .mailbox)
        let logError: (MailScrollerError) -> Void = { error in
            AppLogger.log(message: "Error calling fetchMore: \(error)", category: .mailbox, isError: true)
        }
        if viewMode == .conversations {
            let result = conversationScroller?.fetchMore()
            if case .error(let mailScrollerError) = result { logError(mailScrollerError) }
        } else {
            let result = messageScroller?.fetchMore()
            if case .error(let mailScrollerError) = result { logError(mailScrollerError) }
        }
    }

    private func mailboxItems(messages: [Message]) async -> [MailboxItemCellUIModel] {
        let selectedIds = Set(selectionMode.selectionState.selectedItems.map(\.id))
        let displaySenderEmail = messagesShouldDisplaySenderEmail
        let showLocation = itemsShouldShowLocation

        return await Task(priority: .userInitiated) {
            messages.map { message in
                message.toMailboxItemCellUIModel(
                    selectedIds: selectedIds,
                    displaySenderEmail: displaySenderEmail,
                    showLocation: showLocation
                )
            }
        }
        .value
    }

    private func mailboxItems(conversations: [Conversation]) async -> [MailboxItemCellUIModel] {
        let selectedIds = Set(selectionMode.selectionState.selectedItems.map(\.id))
        let showLocation = itemsShouldShowLocation

        return await Task(priority: .userInitiated) {
            conversations.map { conversation in
                conversation.toMailboxItemCellUIModel(selectedIds: selectedIds, showLocation: showLocation)
            }
        }
        .value
    }
}

// MARK: Pull to refresh

extension MailboxModel {
    func onPullToRefresh() async {
        await dependencies.appContext.pollEventsAndWait()
    }
}

// MARK: Filtering

extension MailboxModel {
    func onUnreadFilterChange() {
        AppLogger.log(message: "unread filter has changed to \(unreadFilter)", category: .mailbox)

        if viewMode == .conversations {
            _ = conversationScroller?.changeFilter(unread: unreadFilter)
        } else {
            _ = messageScroller?.changeFilter(unread: unreadFilter)
        }
    }

    func onIncludeSpamTrashFilterChange() {
        let includeSpamTrash = state.barsState.spamTrashToggleState.includeSpamTrash
        if viewMode == .conversations {
            _ = conversationScroller?.changeInclude(include: includeSpamTrash)
        } else {
            _ = messageScroller?.changeInclude(include: includeSpamTrash)
        }

        Task {
            await updateSelectedMailboxIfNeeded()
        }
    }
}

// MARK: Compose

extension MailboxModel {
    func createDraft() {
        Task {
            do {
                try await draftPresenter.openNewDraft()
            } catch {
                toast = .error(message: error.localizedDescription)
            }
        }
    }

    private func openDraftMessage(messageId: ID) {
        draftPresenter.openDraft(withId: messageId)
    }

    private func createDraft(with mailtoURL: URL) {
        Task {
            do {
                try await draftPresenter.openNewDraft(with: mailtoURL)
            } catch {
                toast = .error(message: error.localizedDescription)
            }
        }
    }

    private func openDraftForShareExtension() {
        Task {
            do {
                try await draftPresenter.openDraftForShareExtension()
            } catch {
                toast = .error(message: error.localizedDescription)
            }
        }
    }
}

// MARK: View actions

extension MailboxModel {
    private func applySelectionStateChangeInstead(mailboxItem: MailboxItemCellUIModel) {
        let isCurrentlySelected = selectionMode.selectionState.selectedItems.contains(mailboxItem.toSelectedItem())
        onMailboxItemSelectionChange(item: mailboxItem, isSelected: !isCurrentlySelected)
    }

    func onMailboxItemTap(item: MailboxItemCellUIModel) {
        guard !selectionMode.selectionState.hasItems else {
            applySelectionStateChangeInstead(mailboxItem: item)
            return
        }
        guard !item.isDraftMessage else {
            openDraftMessage(messageId: item.id)
            return
        }
        open(.mailboxItem(item))
    }

    private func open(_ destination: MailboxDetailDestination) {
        state.openedDetail = destination
        guard layout == .stack else { return }
        destination.append(to: &state.navigationPath)
    }

    func onLongPress(mailboxItem: MailboxItemCellUIModel) {
        guard !selectionMode.selectionState.hasItems else { return }
        onMailboxItemSelectionChange(item: mailboxItem, isSelected: true)
    }

    func onMailboxItemSelectionChange(item: MailboxItemCellUIModel, isSelected: Bool) {
        guard !isOutbox else { return }
        if isSelected {
            let success = selectionMode.selectionModifier.addMailboxItem(item.toSelectedItem())

            if !success {
                toast = .information(message: L10n.Mailbox.selectionLimitReached.string)
            }
        } else {
            selectionMode.selectionModifier.removeMailboxItem(item.toSelectedItem())
        }
    }

    func onMailboxItemStarChange(item: MailboxItemCellUIModel, isStarred: Bool) {
        guard !selectionMode.selectionState.hasItems else {
            applySelectionStateChangeInstead(mailboxItem: item)
            return
        }
        isStarred ? actionStar(ids: [item.id]) : actionUnstar(ids: [item.id])
    }

    func onMailboxItemAttachmentTap(attachmentId: ID, for item: MailboxItemCellUIModel) {
        guard !selectionMode.selectionState.hasItems, let mailbox else {
            applySelectionStateChangeInstead(mailboxItem: item)
            return
        }
        state.attachmentPresented = AttachmentViewConfig(id: attachmentId, mailbox: mailbox)
    }

    func onMailboxItemAction(_ context: SwipeActionContext, toastStateStore: ToastStateStore) {
        guard let mailbox,
            let output = swipeActionsHandler?
                .handle(
                    context,
                    toastStateStore: toastStateStore,
                    viewMode: mailbox.viewMode()
                )
        else { return }
        switch output.sheetType {
        case .labelAs:
            state.labelAsSheetPresented = output
        case .moveTo:
            state.moveToSheetPresented = output
        }
    }
}

// MARK: conversation actions

extension MailboxModel {
    private func actionStar(ids: [ID]) {
        starActionPerformer.star(itemsWithIDs: ids, itemType: viewMode.itemType)
    }

    private func actionUnstar(ids: [ID]) {
        starActionPerformer.unstar(itemsWithIDs: ids, itemType: viewMode.itemType)
    }
}

// MARK: Select All

extension MailboxModel {
    private var unselectedItems: [MailboxSelectedItem] {
        paginatedDataSource.state.items
            .map { $0.toSelectedItem() }
            .filter { !selectionMode.selectionState.selectedItems.contains($0) }
    }

    private var selectAllState: SelectAllState {
        guard selectionMode.selectionState.canSelectMoreItems else {
            return .selectionLimitReached
        }

        return unselectedItems.isEmpty ? .noMoreItemsToSelect : .canSelectMoreItems
    }

    func onSelectAllTapped() {
        switch selectAllState {
        case .canSelectMoreItems:
            selectionMode.selectionModifier.enterSelectAllMode(selecting: unselectedItems)
        case .noMoreItemsToSelect, .selectionLimitReached:
            selectionMode.selectionModifier.deselectAll(stayingInSelectAllMode: true)
        }
    }
}

// MARK: Swipe between conversations

extension MailboxModel {
    func mailboxCursor(startingAt id: ID) async -> MailboxCursorProtocol? {
        do {
            switch viewMode {
            case .conversations:
                return try await conversationScroller?.cursor(lookingAt: id).get()
            case .messages:
                return try await messageScroller?.cursor(lookingAt: id).get()
            }
        } catch {
            AppLogger.log(error: error, category: .mailbox)
            return nil
        }
    }
}

// MARK: Auto-advance

extension EnvironmentValues {
    @Entry var proceedAfterMove: () -> Void = {}
}

extension MailboxModel {
    func proceedAfterMove() {
        if state.nextMessageOnMove == .enabledExplicit {
            goToNextConversationNotifier.notify()
        } else {
            goBackToMailbox()
        }
    }

    private func goBackToMailbox() {
        guard layout == .stack else {
            closeDetail()
            return
        }
        guard !state.navigationPath.isEmpty else { return }
        state.navigationPath.removeLast()
    }

    /// Clears the detail column of the split layout (shows the empty state).
    func closeDetail() {
        state.openedDetail = nil
    }

    /// Switches between the phone stack and the split layout without losing the opened conversation:
    /// the conversation pushed on the stack becomes the detail column's selection and vice versa.
    /// `MailboxModel` itself (list data, selected mailbox, filters) is shared by both layouts.
    func updateLayout(_ newLayout: MailLayout) {
        guard newLayout != layout else { return }
        layout = newLayout

        var path = NavigationPath()
        if newLayout == .stack, let openedDetail = state.openedDetail {
            openedDetail.append(to: &path)
        }
        state.navigationPath = path
    }
}

// MARK: Rating Booster

extension MailboxModel {
    func setupRatingBooster(requestReview: RequestReviewAction, toastStateStore: ToastStateStore) {
        ratingBooster.requestReview = {
            #if QA
                toastStateStore.present(toast: .information(message: "Requesting review now"))
            #else
                requestReview()
            #endif
        }
    }

    func navigationPathChanged(_: NavigationPath, newValue: NavigationPath) {
        if layout == .stack, newValue.isEmpty {
            state.openedDetail = nil
        }
        Task {
            do {
                try await ratingBooster.feed(navigationPath: newValue)
            } catch {
                AppLogger.log(error: error)
            }
        }
    }
}

extension MailboxModel {
    struct State {
        var mailboxTitle: LocalizedStringResource = "".notLocalized.stringResource
        var barsState: MailboxBarsState = .init()

        // Navigation properties
        var attachmentPresented: AttachmentViewConfig?
        var isSearchPresented = false
        var navigationPath: NavigationPath = .init()
        /// The conversation (or message) open in either layout. Survives fold/unfold on iPhone Duo.
        var openedDetail: MailboxDetailDestination?

        var swipeActions: AssignedSwipeActions = .init(left: .noAction, right: .noAction)

        var labelAsSheetPresented: ActionSheetInput?
        var moveToSheetPresented: ActionSheetInput?
        var upsellPresented: UpsellScreenModel?

        var confirmLink: Bool = true
        var nextMessageOnMove: NextMessageOnMove?
    }
}

extension MailboxModel {
    struct Dependencies {
        let appContext: AppContext = .shared
    }
}

extension MailboxItemCellUIModel {
    func toSelectedItem() -> MailboxSelectedItem {
        .init(id: id, isRead: isRead, isStarred: isStarred)
    }
}

enum MailboxDetailDestination: Hashable {
    case mailboxItem(MailboxItemCellUIModel)
    case messageSeed(MailboxMessageSeed)

    func append(to path: inout NavigationPath) {
        switch self {
        case .mailboxItem(let item):
            path.append(item)
        case .messageSeed(let seed):
            path.append(seed)
        }
    }
}
