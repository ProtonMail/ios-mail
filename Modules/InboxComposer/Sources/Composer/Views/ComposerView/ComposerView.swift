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

import Contacts
import InboxCore
import InboxCoreUI
import InboxDesignSystem
import PhotosUI
import ProtonUIFoundations
import SwiftUI
import proton_app_uniffi

struct ComposerView: View {
    @Environment(\.dismissTestable) var dismiss: Dismissable
    @EnvironmentObject var toastStateStore: ToastStateStore
    @StateObject private var model: ComposerModel
    @State var selectedPhotosItems: [PhotosPickerItem] = []
    @State var modalState: ComposerViewModalState?
    @State var attachmentPickerState: AttachmentPickersState = .init()
    private let draftLastScheduledTime: UInt64?

    init(
        draft: AppDraftProtocol,
        draftOrigin: DraftOrigin,
        draftLastScheduledTime: UInt64? = nil,
        contactProvider: ComposerContactProvider,
        isAddingAttachmentsEnabled: Bool,
        onDismiss: @escaping (ComposerDismissReason) -> Void
    ) {
        self._model = StateObject(
            wrappedValue: ComposerModel(
                draft: draft,
                draftOrigin: draftOrigin,
                contactProvider: contactProvider,
                onDismiss: onDismiss,
                contactStore: CNContactStore(),
                photosItemsHandler: .init(),
                cameraImageHandler: .init(),
                fileItemsHandler: .init(),
                isAddingAttachmentsEnabled: isAddingAttachmentsEnabled
            )
        )
        self.draftLastScheduledTime = draftLastScheduledTime
    }

    var body: some View {
        let modalFactory = ComposerViewModalFactory(
            senderAddressPickerSheetModel: .init(
                state: .init(),
                handler: model,
                toastStateStore: toastStateStore,
                dismiss: { modalState = nil }
            ),
            scheduleSendAction: { time in await model.sendMessage(at: time, dismissAction: dismiss) },
            attachmentPickerState: $attachmentPickerState,
            setPasswordAction: { password, hint in await model.setPasswordProtection(password: password, hint: hint) },
            setCustomExpirationDate: { timestamp in await model.setExpirationTime(.custom(timestamp)) }
        )

        NavigationStack {
            VStack(spacing: .zero) {
                ComposerControllerRepresentable(
                    state: model.state,
                    bodyAction: $model.bodyAction,
                    imageProxy: model.imageProxy,
                    invalidAddressAlertStore: model.invalidAddressAlertStore
                ) { event in
                    switch event {
                    case .viewDidDisappear:
                        Task { await model.viewDidDisappear() }

                    case .recipientFieldEvent(let recipientFieldEvent, let group):
                        switch recipientFieldEvent {
                        case .onFieldTap:
                            model.startEditingRecipients(for: group)
                        case .onInputChange(let text):
                            model.matchContact(group: group, text: text)
                        case .onRecipientCopy(let index):
                            model.copyRecipient(group: group, index: index)
                        case .onRecipientRemove(let index):
                            model.removeRecipient(group: group, index: index)
                        case .onRecipientShowPrivacyInfo(let privacyLock):
                            model.showPrivacyInfo(privacyLock: privacyLock)
                        case .onReturnKeyPressed:
                            model.addRecipientFromInput()
                        case .onDeleteKeyPressedInsideEmptyInputField:
                            model.selectLastRecipient(group: group)
                        case .onDeleteKeyPressedOutsideInputField:
                            model.removeRecipientsThatAreSelected(group: group)
                        }

                    case .contactPickerEvent(let event, let group):
                        switch event {
                        case .onInputChange(let text):
                            model.matchContact(group: group, text: text)
                        case .onContactSelected(let contact):
                            model.addContact(group: group, contact: contact)
                        case .onReturnKeyPressedForValidAddress:
                            model.addRecipientFromInput()
                        }

                    case .fromFieldEvent(let event):
                        switch event {
                        case .onFieldTap:
                            modalState = .senderPicker
                        }

                    case .subjectFieldEvent(let event):
                        switch event {
                        case .onStartEditing:
                            model.endEditingRecipients()
                        case .onSubjectChange(let subject):
                            model.updateSubject(value: subject)
                        }

                    case .attachmentEvent(let event):
                        switch event {
                        case .onTap:
                            toastStateStore.present(toast: .comingSoon)
                        case .onRemove(let uiModel):
                            Task { await model.removeAttachment(attachment: uiModel.attachment) }
                        }

                    case .bodyEvent(let event):
                        switch event {
                        case .onStartEditing:
                            model.endEditingRecipients()
                        case .onBodyChange(let body):
                            model.updateBody(value: body)
                        case .onImagesPasted(let images):
                            Task { await model.addAttachments(images: images) }
                        case .onInlineImageRemoved(let cid), .onInlineImageRemovalRequested(let cid):
                            Task { await model.removeAttachment(cid: cid) }
                        case .onInlineImageDispositionChangeRequested(let cid):
                            Task { await model.transformInlineAttachmentToRegular(cid: cid) }
                        case .onReloadAfterMemoryPressure:
                            Task { await model.reloadBodyAfterMemoryPressure() }
                        }

                    case .actionBarEvent(let event):
                        switch event {
                        case .onPickAttachmentSource:
                            modalState = .attachmentPicker
                        case .onPasswordProtection:
                            modalState = model.passwordProtectionState()
                        case .onRemovePasswordProtection:
                            Task { @MainActor in await model.removePasswordProtection() }
                        case .onExpirationTime(let time):
                            Task { @MainActor in await model.setExpirationTime(time) }
                        case .onCustomExpirationTime:
                            modalState = .customExpirationDatePicker(selectedDate: model.state.expirationTime.customDate)
                        case .onDiscardDraft:
                            Task { @MainActor in await model.discardDraft(dismissAction: dismiss) }
                        }
                    }
                }
                .toolbar {
                    toolbarContent
                }
                .disabled(model.state.isSending)
                .animation(.default, value: model.state.isSending)
                .ignoresSafeArea(.container, edges: .vertical)
                .alert(
                    Text(model.attachmentAlertState.presentedError?.title ?? LocalizedStringResource(stringLiteral: .empty)),
                    isPresented: $model.attachmentAlertState.isAlertPresented,
                    presenting: model.attachmentAlertState.presentedError,
                    actions: { actionsForAttachmentAlert(error: $0) },
                    message: { Text($0.message) }
                )
                .alert(model: model.alertBinding)
                .photosPicker(isPresented: $attachmentPickerState.isPhotosPickerPresented, selection: $selectedPhotosItems, preferredItemEncoding: .current)
                .camera(
                    isPresented: $attachmentPickerState.isCameraPresented,
                    onPhotoTaken: { image in
                        Task { await model.addAttachments(images: [image]) }
                    }
                )
                .fileImporter(isPresented: $attachmentPickerState.isFileImporterPresented, onCompletion: model.addAttachments(filePickerResult:))
                .onChange(of: selectedPhotosItems) {
                    Task {
                        let photos = $selectedPhotosItems.wrappedValue
                        $selectedPhotosItems.wrappedValue = []
                        await model.addAttachments(selectedPhotosItems: photos)
                    }
                }
                .sheet(item: $modalState, additionallyObserving: $model.modalAction, content: modalFactory)
                .sheet(item: $model.privacyLockTooltip) { context in
                    LockTooltipView(lock: context.privacyLock)
                        .adaptiveSheetDetents()
                }
                .onChange(of: model.toast) { _, newValue in
                    guard let newValue else { return }
                    toastStateStore.present(toast: newValue)
                    model.toast = nil
                }
                .onLoad {
                    Task { await model.onLoad() }
                }

                Spacer()
            }
            .background(DS.Color.Background.norm)
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        closeToolbarItem

        ToolbarItem(placement: .topBarTrailing) {
            ScheduleSendButton {
                modalState = model.scheduleSendState(lastScheduledTime: draftLastScheduledTime)
            }
            .disabled(!model.state.isSendAvailable)
        }

        if #available(iOS 26, *) {
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
        }

        sendToolbarItem
    }

    /// iOS 27.1+: Close in the cancellation position stays at the top of the iPhone Duo vertical bar.
    @ToolbarContentBuilder
    private var closeToolbarItem: some ToolbarContent {
        if #available(iOS 27.1, *) {
            ToolbarItem(placement: .cancellationAction) {
                closeButton
            }
        } else {
            ToolbarItem(placement: .topBarLeading) {
                closeButton
            }
        }
    }

    private var closeButton: some View {
        ButtonFactory.close {
            Task {
                await model.dismissComposerManually(dismissAction: dismiss)
            }
        }
    }

    /// iOS 27.1+: Send is the prominent action, pinned to the trailing edge (top of the vertical bar on iPhone Duo).
    /// It's a custom view, so it's allowed into the vertical bar explicitly.
    @ToolbarContentBuilder
    private var sendToolbarItem: some ToolbarContent {
        if #available(iOS 27.1, *) {
            ToolbarItem(placement: .topBarPinnedTrailing) {
                sendOrProgress
            }
            .axisBehavior(.verticalPreferred)
        } else {
            ToolbarItem(placement: .topBarTrailing) {
                sendOrProgress
            }
        }
    }

    @ViewBuilder
    private var sendOrProgress: some View {
        if model.state.isSending {
            sendingLoadingIndicator
        } else {
            sendButton
                .disabled(!model.state.isSendAvailable)
        }
    }

    @ViewBuilder
    private var sendButton: some View {
        let action: () -> Void = {
            Task {
                await model.sendMessage(dismissAction: dismiss)
            }
        }
        if #available(iOS 26, *) {
            LiquidGlassSendButton(onTap: action)
        } else {
            SendButton(onTap: action)
        }
    }

    private var sendingLoadingIndicator: some View {
        HStack {
            Text(L10n.Composer.sending)
                .font(.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(DS.Color.Text.norm)
            ProgressView()
                .progressViewStyle(.circular)
                .tint(DS.Color.InteractionBrand.norm)
        }
        .padding(.horizontal, DS.Spacing.standard)
    }

    @ViewBuilder
    private func actionsForAttachmentAlert(error: AttachmentErrorAlertModel) -> some View {
        ForEach(error.actions) { action in
            Button(role: .cancel) {
                if action.removeAttachment {
                    Task { await model.removeAttachments(for: error) }
                }
                model.attachmentAlertState.errorDismissedShowNextError()
            } label: {
                Text(action.title)
            }
        }
    }
}
