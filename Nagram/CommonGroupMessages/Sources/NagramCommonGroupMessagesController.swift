import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import AccountContext
import ItemListUI
import ItemListPeerItem
import NagramStrings

// MARK: NAGRAM — 用户在共同群里的近期发言。
// 服务端没有跨群按发送者搜索的接口：先分页取完共同群，再逐群用 messages.search(from_id:) 取最近几条，合并后按时间倒序列出。

private let maxCommonGroups = 100
private let messagesPerGroup: Int32 = 10
private let searchBatchSize = 4

private struct CommonGroupMessage: Equatable {
    let group: EnginePeer
    let message: EngineMessage

    static func ==(lhs: CommonGroupMessage, rhs: CommonGroupMessage) -> Bool {
        return lhs.group == rhs.group && lhs.message.id == rhs.message.id && lhs.message.stableVersion == rhs.message.stableVersion
    }
}

private struct CommonGroupMessagesState: Equatable {
    var totalGroups: Int?
    var searchedGroups: Int = 0
    var messages: [CommonGroupMessage] = []
    var isFinished: Bool = false
}

private struct CommonGroupMessagesViewState: Equatable {
    var groupByChat: Bool = true
    var expandedGroupIds: Set<EnginePeer.Id> = []
}

private struct GroupedCommonGroupMessages {
    let group: EnginePeer
    var messages: [CommonGroupMessage]
}

private func groupCommonGroupMessages(_ messages: [CommonGroupMessage]) -> [GroupedCommonGroupMessages] {
    var grouped: [GroupedCommonGroupMessages] = []
    var indexByGroupId: [EnginePeer.Id: Int] = [:]
    for item in messages {
        if let index = indexByGroupId[item.group.id] {
            grouped[index].messages.append(item)
        } else {
            indexByGroupId[item.group.id] = grouped.count
            grouped.append(GroupedCommonGroupMessages(group: item.group, messages: [item]))
        }
    }
    return grouped
}

private final class CommonGroupMessagesArguments {
    let context: AccountContext
    let openMessage: (EngineMessage) -> Void
    let toggleGroupByChat: (Bool) -> Void
    let toggleGroupExpanded: (EnginePeer.Id) -> Void

    init(
        context: AccountContext,
        openMessage: @escaping (EngineMessage) -> Void,
        toggleGroupByChat: @escaping (Bool) -> Void,
        toggleGroupExpanded: @escaping (EnginePeer.Id) -> Void
    ) {
        self.context = context
        self.openMessage = openMessage
        self.toggleGroupByChat = toggleGroupByChat
        self.toggleGroupExpanded = toggleGroupExpanded
    }
}

private enum CommonGroupMessagesSection: Int32 {
    case options
    case messages
}

private enum CommonGroupMessagesEntryId: Hashable {
    case groupByChatToggle
    case progress
    case flatMessage(EngineMessage.Id)
    case groupSummary(EnginePeer.Id)
    case groupedMessage(EngineMessage.Id)
}

private enum CommonGroupMessagesEntry: ItemListNodeEntry {
    case groupByChatToggle(String, Bool)
    case progress(String)
    case groupSummary(Int, CommonGroupMessage, Int, Bool, String, String)
    case groupedMessage(Int, CommonGroupMessage, String, String)
    case message(Int, CommonGroupMessage, String, String)

    var section: ItemListSectionId {
        switch self {
        case .groupByChatToggle:
            return CommonGroupMessagesSection.options.rawValue
        case .progress, .groupSummary, .groupedMessage, .message:
            return CommonGroupMessagesSection.messages.rawValue
        }
    }

    var stableId: CommonGroupMessagesEntryId {
        switch self {
        case .groupByChatToggle:
            return .groupByChatToggle
        case .progress:
            return .progress
        case let .groupSummary(_, item, _, _, _, _):
            return .groupSummary(item.group.id)
        case let .groupedMessage(_, item, _, _):
            return .groupedMessage(item.message.id)
        case let .message(_, item, _, _):
            return .flatMessage(item.message.id)
        }
    }

    private var sortIndex: Int {
        switch self {
        case .groupByChatToggle:
            return 0
        case .progress:
            return -1
        case let .groupSummary(index, _, _, _, _, _),
             let .groupedMessage(index, _, _, _),
             let .message(index, _, _, _):
            return index
        }
    }

    static func ==(lhs: CommonGroupMessagesEntry, rhs: CommonGroupMessagesEntry) -> Bool {
        switch lhs {
        case let .groupByChatToggle(title, value):
            if case .groupByChatToggle(title, value) = rhs {
                return true
            }
            return false
        case let .progress(text):
            if case .progress(text) = rhs {
                return true
            }
            return false
        case let .groupSummary(index, item, count, isExpanded, text, date):
            if case .groupSummary(index, item, count, isExpanded, text, date) = rhs {
                return true
            }
            return false
        case let .groupedMessage(index, item, text, date):
            if case .groupedMessage(index, item, text, date) = rhs {
                return true
            }
            return false
        case let .message(index, item, text, date):
            if case .message(index, item, text, date) = rhs {
                return true
            }
            return false
        }
    }

    static func <(lhs: CommonGroupMessagesEntry, rhs: CommonGroupMessagesEntry) -> Bool {
        if lhs.section != rhs.section {
            return lhs.section < rhs.section
        }
        return lhs.sortIndex < rhs.sortIndex
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! CommonGroupMessagesArguments
        switch self {
        case let .groupByChatToggle(title, value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: title, value: value, sectionId: self.section, style: .blocks, updated: { updatedValue in
                arguments.toggleGroupByChat(updatedValue)
            })
        case let .progress(text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
        case let .groupSummary(_, item, count, _, text, date):
            let message = item.message
            let groupId = item.group.id
            let labelText = count > 1 ? "\(date) · \(count)" : date
            return ItemListPeerItem(presentationData: presentationData, systemStyle: .glass, dateTimeFormat: PresentationDateTimeFormat(), nameDisplayOrder: .firstLast, context: arguments.context, peer: item.group, presence: nil, text: .text(text, .secondary), label: .text(labelText, .standard, nil, false), editing: ItemListPeerItemEditing(editable: false, editing: false, revealed: false), switchValue: nil, enabled: true, selectable: true, sectionId: self.section, action: {
                if count > 1 {
                    arguments.toggleGroupExpanded(groupId)
                } else {
                    arguments.openMessage(message)
                }
            }, setPeerIdWithRevealedOptions: { _, _ in }, removePeer: { _ in })
        case let .groupedMessage(_, item, text, date):
            let message = item.message
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: text, label: date, labelStyle: .text, sectionId: self.section, style: .blocks, disclosureStyle: .arrow, action: {
                arguments.openMessage(message)
            })
        case let .message(_, item, text, date):
            let message = item.message
            return ItemListPeerItem(presentationData: presentationData, systemStyle: .glass, dateTimeFormat: PresentationDateTimeFormat(), nameDisplayOrder: .firstLast, context: arguments.context, peer: item.group, presence: nil, text: .text(text, .secondary), label: .text(date, .standard, nil, false), editing: ItemListPeerItemEditing(editable: false, editing: false, revealed: false), switchValue: nil, enabled: true, selectable: true, sectionId: self.section, action: {
                arguments.openMessage(message)
            }, setPeerIdWithRevealedOptions: { _, _ in }, removePeer: { _ in })
        }
    }
}

/// 逐批搜索共同群里该用户的消息；每批完成后更新一次状态。
private final class CommonGroupMessagesLoader {
    private let context: AccountContext
    private let userPeerId: EnginePeer.Id
    private let groupsContext: GroupsInCommonContext
    private var groupsDisposable: Disposable?
    private let searchDisposable = MetaDisposable()
    private var groups: [EnginePeer] = []
    private var didStartSearch = false

    private var stateValue = CommonGroupMessagesState() {
        didSet {
            self.statePromise.set(self.stateValue)
        }
    }
    private let statePromise = ValuePromise<CommonGroupMessagesState>(CommonGroupMessagesState())
    var state: Signal<CommonGroupMessagesState, NoError> {
        return self.statePromise.get()
    }

    init(context: AccountContext, userPeerId: EnginePeer.Id) {
        self.context = context
        self.userPeerId = userPeerId
        self.groupsContext = GroupsInCommonContext(account: context.account, peerId: userPeerId)

        self.groupsDisposable = (self.groupsContext.state
        |> deliverOnMainQueue).startStrict(next: { [weak self] state in
            guard let self, !self.didStartSearch else {
                return
            }
            guard case let .ready(canLoadMore) = state.dataState else {
                return
            }
            if canLoadMore && state.peers.count < maxCommonGroups {
                self.groupsContext.loadMore()
                return
            }
            self.didStartSearch = true
            self.groups = state.peers.prefix(maxCommonGroups).compactMap { renderedPeer in
                return renderedPeer.peer.flatMap(EnginePeer.init)
            }
            var updated = self.stateValue
            updated.totalGroups = self.groups.count
            self.stateValue = updated
            self.searchNextBatch(from: 0)
        })
    }

    deinit {
        self.groupsDisposable?.dispose()
        self.searchDisposable.dispose()
    }

    private func searchNextBatch(from start: Int) {
        guard start < self.groups.count else {
            var updated = self.stateValue
            updated.isFinished = true
            self.stateValue = updated
            return
        }
        let batch = Array(self.groups[start ..< min(start + searchBatchSize, self.groups.count)])
        let userPeerId = self.userPeerId
        let signals: [Signal<[CommonGroupMessage], NoError>] = batch.map { group in
            return self.context.engine.messages.searchMessages(location: .peer(peerId: group.id, fromId: userPeerId, tags: nil, reactions: nil, threadId: nil, minDate: nil, maxDate: nil), query: "", state: nil, limit: messagesPerGroup)
            |> take(1)
            |> map { result -> [CommonGroupMessage] in
                return result.0.messages.map { CommonGroupMessage(group: group, message: EngineMessage($0)) }
            }
        }
        self.searchDisposable.set((combineLatest(signals)
        |> deliverOnMainQueue).startStrict(next: { [weak self] results in
            guard let self else {
                return
            }
            var updated = self.stateValue
            updated.searchedGroups += batch.count
            updated.messages.append(contentsOf: results.flatMap { $0 })
            updated.messages.sort(by: { lhs, rhs in
                if lhs.message.timestamp != rhs.message.timestamp {
                    return lhs.message.timestamp > rhs.message.timestamp
                }
                return lhs.message.index > rhs.message.index
            })
            self.stateValue = updated
            self.searchNextBatch(from: start + batch.count)
        }))
    }
}

public func nagramCommonGroupMessagesController(context: AccountContext, userPeerId: EnginePeer.Id) -> ViewController {
    let loader = CommonGroupMessagesLoader(context: context, userPeerId: userPeerId)
    let viewStateValue = Atomic(value: CommonGroupMessagesViewState())
    let viewStatePromise = ValuePromise(CommonGroupMessagesViewState(), ignoreRepeated: true)
    let updateViewState: ((CommonGroupMessagesViewState) -> CommonGroupMessagesViewState) -> Void = { f in
        viewStatePromise.set(viewStateValue.modify { f($0) })
    }

    var openMessageImpl: ((EngineMessage) -> Void)?
    let arguments = CommonGroupMessagesArguments(
        context: context,
        openMessage: { message in
            openMessageImpl?(message)
        },
        toggleGroupByChat: { value in
            updateViewState { state in
                var updated = state
                updated.groupByChat = value
                return updated
            }
        },
        toggleGroupExpanded: { groupId in
            updateViewState { state in
                var updated = state
                if updated.expandedGroupIds.contains(groupId) {
                    updated.expandedGroupIds.remove(groupId)
                } else {
                    updated.expandedGroupIds.insert(groupId)
                }
                return updated
            }
        }
    )

    let signal = combineLatest(queue: .mainQueue(),
        context.sharedContext.presentationData,
        loader.state,
        viewStatePromise.get()
    )
    |> map { presentationData, state, viewState -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let lang = presentationData.strings.baseLanguageCode
        var entries: [CommonGroupMessagesEntry] = []
        if !state.messages.isEmpty {
            entries.append(.groupByChatToggle(ngI18n("Nagram.CommonGroupMessages.GroupByChat", lang), viewState.groupByChat))
        }
        if let totalGroups = state.totalGroups, totalGroups > 0 {
            let progressKey = state.isFinished ? "Nagram.CommonGroupMessages.Searched" : "Nagram.CommonGroupMessages.Searching"
            let progress = ngI18n(progressKey, lang)
                .replacingOccurrences(of: "{searched}", with: "\(state.searchedGroups)")
                .replacingOccurrences(of: "{total}", with: "\(totalGroups)")
            entries.append(.progress(progress))
        }
        let now = Int32(Date().timeIntervalSince1970)
        let contentSettings = context.currentContentSettings.with { $0 }
        let formatMessage: (CommonGroupMessage) -> (String, String) = { item in
            let text = descriptionStringForMessage(contentSettings: contentSettings, message: item.message, strings: presentationData.strings, nameDisplayOrder: presentationData.nameDisplayOrder, dateTimeFormat: presentationData.dateTimeFormat, accountPeerId: context.account.peerId).0.string
            let date = stringForRelativeTimestamp(strings: presentationData.strings, relativeTimestamp: item.message.timestamp, relativeTo: now, dateTimeFormat: presentationData.dateTimeFormat)
            return (text.replacingOccurrences(of: "\n", with: " "), date)
        }

        if viewState.groupByChat {
            var sortIndex = 0
            for grouped in groupCommonGroupMessages(state.messages) {
                guard let latest = grouped.messages.first else {
                    continue
                }
                let isExpanded = grouped.messages.count > 1 && viewState.expandedGroupIds.contains(grouped.group.id)
                let (latestText, latestDate) = formatMessage(latest)
                entries.append(.groupSummary(sortIndex, latest, grouped.messages.count, isExpanded, latestText, latestDate))
                sortIndex += 1
                if isExpanded {
                    for item in grouped.messages {
                        let (text, date) = formatMessage(item)
                        entries.append(.groupedMessage(sortIndex, item, text, date))
                        sortIndex += 1
                    }
                }
            }
        } else {
            for (index, item) in state.messages.enumerated() {
                let (text, date) = formatMessage(item)
                entries.append(.message(index, item, text, date))
            }
        }

        let emptyStateItem: ItemListControllerEmptyStateItem?
        if !state.messages.isEmpty {
            emptyStateItem = nil
        } else if state.isFinished {
            emptyStateItem = ItemListTextEmptyStateItem(text: ngI18n("Nagram.CommonGroupMessages.Empty", lang))
        } else {
            emptyStateItem = ItemListLoadingIndicatorEmptyStateItem(theme: presentationData.theme)
        }

        let controllerState = ItemListControllerState(
            presentationData: ItemListPresentationData(presentationData),
            title: .text(ngI18n("Nagram.CommonGroupMessages", lang)),
            leftNavigationButton: nil,
            rightNavigationButton: nil,
            backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back)
        )
        let listState = ItemListNodeState(
            presentationData: ItemListPresentationData(presentationData),
            entries: entries,
            style: .blocks,
            emptyStateItem: emptyStateItem,
            animateChanges: true
        )
        return (controllerState, (listState, arguments))
    }
    |> afterDisposed {
        // 列表关闭时释放搜索。
        let _ = loader
    }

    let controller = ItemListController(context: context, state: signal)
    controller.navigationPresentation = .default
    openMessageImpl = { [weak controller] message in
        guard let controller, let navigationController = controller.navigationController as? NavigationController else {
            return
        }
        guard let peer = message.peers[message.id.peerId].flatMap(EnginePeer.init) else {
            return
        }
        context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), subject: .message(id: .id(message.id), highlight: ChatControllerSubject.MessageHighlight(quote: nil), timecode: nil, setupReply: false), keepStack: .always, useExisting: false))
    }
    return controller
}
