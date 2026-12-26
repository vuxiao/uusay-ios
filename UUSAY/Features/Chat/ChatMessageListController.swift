import SwiftUI
import UIKit

/// UIKit-backed message list. The table view is the single owner of scroll
/// position, bottom-following, and insertion anchoring. SwiftUI only renders
/// message rows through UIHostingConfiguration.
struct ChatMessageListCallbacks {
    var onToggleWork: (String) -> Void
    var onEditUserMessage: (String) -> Void
    var onQuoteText: (String) -> Void
    var onFork: (String) -> Void
    var onRetry: (String) -> Void
}

struct ChatMessageListRepresentable: UIViewControllerRepresentable {
    let store: AppStore
    let messages: [DisplayMessage]
    let sessionId: String?
    let topInset: CGFloat
    let bottomInset: CGFloat
    let scrollToBottomToken: Int
    let callbacks: ChatMessageListCallbacks
    let onScrolledUpChange: (Bool) -> Void

    func makeUIViewController(context: Context) -> ChatMessageListViewController {
        let controller = ChatMessageListViewController(store: store, callbacks: callbacks)
        controller.onScrolledUpChange = onScrolledUpChange
        controller.update(topInset: topInset, bottomInset: bottomInset)
        controller.update(messages: messages, sessionId: sessionId)
        controller.lastScrollToBottomToken = scrollToBottomToken
        return controller
    }

    func updateUIViewController(_ controller: ChatMessageListViewController, context: Context) {
        controller.callbacks = callbacks
        controller.onScrolledUpChange = onScrolledUpChange
        controller.update(topInset: topInset, bottomInset: bottomInset)
        controller.update(messages: messages, sessionId: sessionId)
        if controller.lastScrollToBottomToken != scrollToBottomToken {
            controller.lastScrollToBottomToken = scrollToBottomToken
            controller.animateToBottom()
        }
    }
}

@MainActor
final class ChatMessageListViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let store: AppStore
    var callbacks: ChatMessageListCallbacks
    var onScrolledUpChange: ((Bool) -> Void)?

    private var messages: [DisplayMessage] = []
    private var currentSessionId: String?
    private var followTail = true
    private var lastReportedScrolledUp = false
    var lastScrollToBottomToken = 0

    private static let cellReuseID = "ChatMessageCell"

    init(store: AppStore, callbacks: ChatMessageListCallbacks) {
        self.store = store
        self.callbacks = callbacks
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.isOpaque = false
        view.clipsToBounds = true

        tableView.translatesAutoresizingMaskIntoConstraints = true
        tableView.frame = view.bounds
        tableView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        tableView.backgroundColor = .clear
        tableView.isOpaque = false
        tableView.separatorStyle = .none
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 132
        tableView.contentInsetAdjustmentBehavior = .never
        tableView.allowsSelection = false
        tableView.alwaysBounceVertical = true
        tableView.isPrefetchingEnabled = false
        tableView.keyboardDismissMode = .interactive
        tableView.showsVerticalScrollIndicator = true
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(ChatMessageCell.self, forCellReuseIdentifier: Self.cellReuseID)
        if #available(iOS 26.0, *) {
            tableView.topEdgeEffect.style = .soft
            tableView.bottomEdgeEffect.style = .soft
        }
        view.addSubview(tableView)
    }

    func update(topInset: CGFloat, bottomInset: CGFloat) {
        let newTop = max(0, topInset)
        let newBottom = max(0, bottomInset)
        let oldTop = tableView.contentInset.top
        let oldBottom = tableView.contentInset.bottom
        guard abs(oldTop - newTop) > 0.25 || abs(oldBottom - newBottom) > 0.25 else { return }

        let wasAtBottom = followTail || distanceFromBottom <= 24
        var insets = tableView.contentInset
        insets.top = newTop
        insets.bottom = newBottom
        tableView.contentInset = insets
        tableView.verticalScrollIndicatorInsets = UIEdgeInsets(top: newTop, left: 0, bottom: newBottom, right: 0)
        if wasAtBottom {
            followTail = true
            pinToBottom()
        }
    }

    func update(messages newMessages: [DisplayMessage], sessionId newSessionId: String?) {
        let sessionChanged = currentSessionId != newSessionId
        if sessionChanged {
            currentSessionId = newSessionId
            messages = newMessages
            followTail = true
            reportScrolledUp(false)
            tableView.reloadData()
            tableView.layoutIfNeeded()
            jumpToBottom()
            return
        }

        let oldMessages = messages
        let idsChanged = oldMessages.count != newMessages.count
            || zip(oldMessages, newMessages).contains(where: { $0.id != $1.id })
        if idsChanged {
            let grew = newMessages.count > oldMessages.count
            messages = newMessages
            tableView.reloadData()
            tableView.layoutIfNeeded()
            if grew { followTail = true }
            if followTail { jumpToBottom() } else { updateScrolledState() }
            return
        }

        var changedRows: [Int] = []
        if newMessages.count == oldMessages.count {
            for i in newMessages.indices where oldMessages[i] != newMessages[i] {
                changedRows.append(i)
            }
        }
        guard !changedRows.isEmpty else { return }
        messages = newMessages
        for row in changedRows {
            let indexPath = IndexPath(row: row, section: 0)
            if let cell = tableView.cellForRow(at: indexPath) {
                configure(cell, message: newMessages[row])
            }
        }
        UIView.performWithoutAnimation {
            tableView.beginUpdates()
            tableView.endUpdates()
        }
        if followTail {
            pinToBottom()
        } else {
            updateScrolledState()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if followTail {
            pinToBottom()
        }
    }

    private var distanceFromBottom: CGFloat {
        let visibleBottom = tableView.contentOffset.y + tableView.bounds.height - tableView.contentInset.bottom
        return max(0, tableView.contentSize.height - visibleBottom)
    }

    private var targetBottomOffset: CGFloat {
        max(-tableView.contentInset.top, tableView.contentSize.height - tableView.bounds.height + tableView.contentInset.bottom)
    }

    private func jumpToBottom() {
        followTail = true
        let rowCount = tableView.numberOfRows(inSection: 0)
        if rowCount > 0 {
            tableView.scrollToRow(at: IndexPath(row: rowCount - 1, section: 0), at: .bottom, animated: false)
        }
        tableView.layoutIfNeeded()
        let y = targetBottomOffset
        if abs(tableView.contentOffset.y - y) > 0.5 {
            tableView.setContentOffset(CGPoint(x: 0, y: y), animated: false)
        }
        reportScrolledUp(false)
    }

    private func pinToBottom() {
        let y = targetBottomOffset
        if abs(tableView.contentOffset.y - y) > 0.5 {
            tableView.setContentOffset(CGPoint(x: 0, y: y), animated: false)
        }
        reportScrolledUp(false)
    }

    func animateToBottom() {
        followTail = true
        tableView.layoutIfNeeded()
        let y = targetBottomOffset
        let start = tableView.contentOffset.y
        guard abs(start - y) > 0.5 else {
            reportScrolledUp(false)
            return
        }
        UIView.animate(withDuration: 0.32, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) {
            self.tableView.setContentOffset(CGPoint(x: 0, y: y), animated: false)
        } completion: { _ in
            self.pinToBottom()
        }
    }

    private func reportScrolledUp(_ scrolledUp: Bool) {
        guard scrolledUp != lastReportedScrolledUp else { return }
        lastReportedScrolledUp = scrolledUp
        onScrolledUpChange?(scrolledUp)
    }

    private func updateScrolledState() {
        let distance = distanceFromBottom
        let isAtBottom = distance <= 24 || tableView.contentSize.height <= tableView.bounds.height - tableView.contentInset.top - tableView.contentInset.bottom + 2
        let userScrolling = tableView.isDragging || tableView.isDecelerating
        if userScrolling {
            if isAtBottom {
                followTail = true
            } else if distance > 40 {
                followTail = false
            }
        }
        reportScrolledUp(!isAtBottom)
    }

    // MARK: - UIScrollViewDelegate

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateScrolledState()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            updateScrolledState()
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        updateScrolledState()
    }

    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        followTail = false
        return true
    }

    // MARK: - UITableViewDataSource

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        messages.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: Self.cellReuseID, for: indexPath)
        configure(cell, message: messages[indexPath.row])
        return cell
    }

    private func configure(_ cell: UITableViewCell, message: DisplayMessage) {
        let callbacks = self.callbacks
        let store = self.store
        let msgId = message.id
        let configuration = UIHostingConfiguration {
            MessageRowView(
                message: message,
                onToggleWork: { callbacks.onToggleWork(msgId) },
                onEditUserMessage: { callbacks.onEditUserMessage(msgId) },
                onQuoteText: { text in callbacks.onQuoteText(text) },
                onFork: { callbacks.onFork(msgId) },
                onRetry: { callbacks.onRetry(msgId) }
            )
            .environment(store)
            .padding(.horizontal, UUSAYTheme.screenSideMargin)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .margins(.all, 0)
        .background(Color.clear)
        cell.contentConfiguration = configuration
        cell.backgroundColor = .clear
        cell.contentView.backgroundColor = .clear
    }
}

final class ChatMessageCell: UITableViewCell {
    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .none
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}