//
//  NetsplitApp.swift
//  Netsplit
//
//  Created by Richard Stokes on 7/16/26.
//

import AppKit
import SwiftUI
import UserNotifications

enum AppSceneID {
    // SwiftUI uses this identity for persisted window state. Keep it stable.
    static let mainWindow = "main"
    static let aboutWindow = "about"
}

enum IRCHistoryNavigationDirection {
    case back
    case forward
}

enum IRCHistoryNavigationShortcut {
    // Virtual key codes are stable for the arrow keys across macOS keyboard layouts.
    private static let leftArrowKeyCode: UInt16 = 123
    private static let rightArrowKeyCode: UInt16 = 124

    static func direction(
        keyCode: UInt16,
        charactersIgnoringModifiers: String?
    ) -> IRCHistoryNavigationDirection? {
        // Logi Options can implement its Back and Forward actions as
        // Command-Left Arrow and Command-Right Arrow key events.
        switch keyCode {
        case leftArrowKeyCode:
            return .back
        case rightArrowKeyCode:
            return .forward
        default:
            break
        }

        switch charactersIgnoringModifiers {
        case "[":
            return .back
        case "]":
            return .forward
        default:
            return nil
        }
    }

    static func direction(mouseButtonNumber: Int) -> IRCHistoryNavigationDirection? {
        switch mouseButtonNumber {
        case 3:
            return .back
        case 4:
            return .forward
        default:
            return nil
        }
    }
}

final class NetsplitAppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    weak var state: IRCAppState? {
        didSet { deliverPendingNotificationDestination() }
    }
    weak var mainWindow: NSWindow?
    private var isTerminating = false
    private var hasRepliedToTermination = false
    private var shortcutMonitor: Any?
    private var pendingNotificationDestination: NotificationDestination?
    private let swipeCommitThreshold: CGFloat = 0.25

    private enum NotificationDestination {
        case mention(IRCMentionNotificationDestination)
        case directMessage(IRCDirectMessageNotificationDestination)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        let notifications = NSWorkspace.shared.notificationCenter
        notifications.addObserver(
            self,
            selector: #selector(workspaceWillSleep),
            name: NSWorkspace.willSleepNotification,
            object: nil
        )
        notifications.addObserver(
            self,
            selector: #selector(workspaceDidWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )

        // Handle conversation, server, pane, and history shortcuts before
        // AppKit turns Command-W into Close Window or delivers shortcut input
        // elsewhere.
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .otherMouseDown, .scrollWheel, .swipe]
        ) { [weak self] event in
            guard let self else { return event }
            return self.handleShortcutEvent(event)
        }
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        if let shortcutMonitor {
            NSEvent.removeMonitor(shortcutMonitor)
        }
    }

    @objc private func workspaceWillSleep(_ notification: Notification) {
        state?.systemWillSleep()
    }

    @objc private func workspaceDidWake(_ notification: Notification) {
        state?.systemDidWake()
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        guard response.actionIdentifier != UNNotificationDismissActionIdentifier,
              let serverIDValue = response.notification.request.content.userInfo["serverID"] as? String,
              let serverID = UUID(uuidString: serverIDValue) else {
            completionHandler()
            return
        }

        let userInfo = response.notification.request.content.userInfo
        let destination: NotificationDestination
        if let nickname = userInfo["directMessageNickname"] as? String, !nickname.isEmpty {
            destination = .directMessage(
                IRCDirectMessageNotificationDestination(serverID: serverID, nickname: nickname)
            )
        } else if let channelName = userInfo["channelName"] as? String, !channelName.isEmpty {
            destination = .mention(
                IRCMentionNotificationDestination(serverID: serverID, channelName: channelName)
            )
        } else {
            completionHandler()
            return
        }

        DispatchQueue.main.async { [weak self] in
            self?.openNotification(destination)
            NSApp.activate(ignoringOtherApps: true)
            self?.mainWindow?.makeKeyAndOrderFront(nil)
            completionHandler()
        }
    }

    private func openNotification(_ destination: NotificationDestination) {
        guard let state else {
            pendingNotificationDestination = destination
            return
        }
        pendingNotificationDestination = nil
        switch destination {
        case .mention(let destination):
            state.openMentionNotification(destination)
        case .directMessage(let destination):
            state.openDirectMessageNotification(destination)
        }
    }

    private func deliverPendingNotificationDestination() {
        guard let pendingNotificationDestination, state != nil else { return }
        openNotification(pendingNotificationDestination)
    }

    private func handleShortcutEvent(_ event: NSEvent) -> NSEvent? {
        guard event.window === mainWindow, mainWindow?.attachedSheet == nil else { return event }

        switch event.type {
        case .keyDown:
            let shortcutModifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard !event.isARepeat,
                  shortcutModifiers == .command else { return event }

            if let direction = IRCHistoryNavigationShortcut.direction(
                keyCode: event.keyCode,
                charactersIgnoringModifiers: event.charactersIgnoringModifiers
            ) {
                switch direction {
                case .back:
                    if state?.canNavigateBack == true {
                        state?.navigateBack()
                    }
                case .forward:
                    if state?.canNavigateForward == true {
                        state?.navigateForward()
                    }
                }
                return nil
            }

            switch event.charactersIgnoringModifiers?.lowercased() {
            case "w" where state?.canCloseActiveSelection == true:
                state?.closeActiveSelection()
                return nil
            case "e":
                state?.toggleServerChannelPane()
                return nil
            case "k":
                state?.presentJumpPalette()
                return nil
            case let digit? where digit.count == 1 && ("1"..."9").contains(digit):
                guard let number = Int(digit), state?.selectActiveServer(number: number) == true else {
                    return event
                }
                return nil
            default:
                return event
            }

        case .otherMouseDown:
            // Middle click closes the sidebar row under the pointer, like
            // closing a browser tab. It never reaches trackpad users, who
            // keep Command-W and the context menu.
            if event.buttonNumber == 2 {
                guard let item = IRCSidebarRowMarker.item(at: event) else { return event }
                state?.close(item)
                return nil
            }
            guard let direction = IRCHistoryNavigationShortcut.direction(
                mouseButtonNumber: event.buttonNumber
            ) else { return event }
            switch direction {
            case .back where state?.canNavigateBack == true:
                state?.navigateBack()
                return nil
            case .forward where state?.canNavigateForward == true:
                state?.navigateForward()
                return nil
            default:
                return event
            }

        case .scrollWheel:
            return beginSwipeTracking(with: event) ? nil : event

        case .swipe:
            if event.deltaX > 0, state?.canNavigateBack == true {
                state?.navigateBack()
                return nil
            }
            if event.deltaX < 0, state?.canNavigateForward == true {
                state?.navigateForward()
                return nil
            }
            return event

        default:
            return event
        }
    }

    private func beginSwipeTracking(with event: NSEvent) -> Bool {
        guard event.phase == .began || event.phase == .changed,
              NSEvent.isSwipeTrackingFromScrollEventsEnabled,
              abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY),
              let state else { return false }

        let canGoBack = state.canNavigateBack
        let canGoForward = state.canNavigateForward
        guard (event.scrollingDeltaX > 0 && canGoBack) ||
              (event.scrollingDeltaX < 0 && canGoForward) else { return false }

        var didNavigate = false
        event.trackSwipeEvent(
            options: [.lockDirection, .clampGestureAmount],
            dampenAmountThresholdMin: canGoForward ? -1 : 0,
            max: canGoBack ? 1 : 0
        ) { [weak self] amount, phase, isComplete, _ in
            guard let self, !didNavigate else { return }

            // Commit once the gesture is clearly intentional instead of
            // waiting for finger lift or AppKit's settling animation. Keep the
            // completed amount as a fallback so a short, fast flick still
            // follows system behavior.
            let reachedPhysicalThreshold = phase == .changed && abs(amount) >= swipeCommitThreshold
            let systemCommittedSwipe = isComplete && abs(amount) >= 1
            guard reachedPhysicalThreshold || systemCommittedSwipe else { return }

            didNavigate = true
            if amount > 0 {
                state.navigateBack()
            } else if amount < 0 {
                state.navigateForward()
            }
        }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !isTerminating else { return .terminateNow }
        guard let state else { return .terminateNow }
        isTerminating = true

        state.quitAllConnections { [weak self] in
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.hasRepliedToTermination else { return }
                self.hasRepliedToTermination = true
                sender.reply(toApplicationShouldTerminate: true)
            }
        }
        return .terminateLater
    }
}

@main
struct NetsplitApp: App {
    @StateObject private var state = IRCAppState()
    @NSApplicationDelegateAdaptor(NetsplitAppDelegate.self) private var appDelegate

    init() {
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    var body: some Scene {
        WindowGroup(id: AppSceneID.mainWindow) {
            ContentView(state: state)
                .frame(minWidth: 920, minHeight: 620)
                .ircApplicationAppearance(state.applicationAppearance)
                .background {
                    // Resolve this scene's window directly. NSApp.keyWindow may
                    // be the About or Settings window when this view updates.
                    MainWindowReader { window in
                        appDelegate.mainWindow = window
                        // The toolbar has no use for the app name. The title
                        // stays set for the Window menu and Mission Control.
                        window?.titleVisibility = .hidden
                    }
                }
                .onAppear {
                    appDelegate.state = state
                    state.appIcon.applyToRunningApplication()
                }
                .onChange(of: state.appIcon) { _, appIcon in
                    appIcon.applyToRunningApplication()
                }
                .onOpenURL { url in
                    guard state.openIRCURL(url) else { return }
                    NSApp.activate(ignoringOtherApps: true)
                    appDelegate.mainWindow?.makeKeyAndOrderFront(nil)
                }
                .task {
                    guard !NetsplitLaunchEnvironment.currentProcessIsInTestMode else { return }
                    state.connectProfilesConfiguredForLaunch()
                }
        }
        .commands {
            CommandGroup(replacing: .appInfo) {
                OpenAboutWindowButton()
            }
            CommandGroup(after: .newItem) {
                Button("Close Current Conversation") {
                    state.closeActiveSelection()
                }
                .keyboardShortcut("w", modifiers: [.command])
                .disabled(!state.canCloseActiveSelection)
            }
            CommandMenu("Connection") {
                Button("Browse Channels…") {
                    state.requestChannelListing()
                }
                .keyboardShortcut("l", modifiers: [.command])
                .disabled(!state.canBrowseSelectedChannels)
                Button("Show Connections") { state.showConnections() }
            }
            CommandMenu("Navigate") {
                Button("Jump to Server or Conversation…") { state.presentJumpPalette() }
                    .keyboardShortcut("k", modifiers: [.command])
                Divider()
                Button("Back") { state.navigateBack() }
                    .keyboardShortcut("[", modifiers: [.command])
                    .disabled(!state.canNavigateBack)
                Button("Forward") { state.navigateForward() }
                    .keyboardShortcut("]", modifiers: [.command])
                    .disabled(!state.canNavigateForward)
                if !state.activeProfiles.isEmpty {
                    Divider()
                    ForEach(Array(state.activeProfiles.prefix(9).enumerated()), id: \.element.id) { index, profile in
                        Button("Server \(index + 1): \(profile.name)") {
                            state.selectActiveServer(number: index + 1)
                        }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: [.command])
                    }
                }
                Divider()
                Button("Move Focus to Sidebar") { state.requestSidebarFocus() }
                    .keyboardShortcut("s", modifiers: [.command, .control])
                Button("Move Focus to Message Field") { state.requestComposerFocus() }
                    .keyboardShortcut("m", modifiers: [.command, .control])
                    .disabled(state.selection == nil || state.selection == .connectionCenter)
            }
            CommandGroup(after: .toolbar) {
                Button(state.showsServerChannelPane ? "Hide Server/Channel Pane" : "Show Server/Channel Pane") {
                    state.toggleServerChannelPane()
                }
                .keyboardShortcut("e", modifiers: [.command])
                Divider()
                Button(state.showsMemberList ? "Hide Members" : "Show Members") {
                    state.toggleMemberList()
                }
                .keyboardShortcut("b", modifiers: [.command])
                .disabled(!state.canToggleMemberList)
                Button(state.showsTopicBar ? "Hide Topic Bar" : "Show Topic Bar") {
                    state.toggleTopicBar()
                }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                Divider()
                Button("Zoom In") { state.adjustTranscriptFontSize(by: 1) }
                    .keyboardShortcut("+", modifiers: [.command])
                Button("Zoom Out") { state.adjustTranscriptFontSize(by: -1) }
                    .keyboardShortcut("-", modifiers: [.command])
                Divider()
                Button("Actual Size") { state.resetTranscriptFontSize() }
                    .keyboardShortcut("0", modifiers: [.command])
                if state.receivesDCCFiles {
                    Divider()
                    OpenDCCFileTransfersWindowButton()
                        .disabled(state.dccFileTransferCount == 0)
                }
            }
        }
        Window("About Netsplit", id: AppSceneID.aboutWindow) {
            AboutView()
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        Window("File Transfers", id: DCCFileTransferWindow.sceneID) {
            DCCFileTransferWindowView(
                transferStore: state.dccFileTransferStore,
                cancel: { state.cancelDCCFileTransfer($0) },
                dismiss: { state.dismissDCCFileTransfer($0) }
            )
                .ircApplicationAppearance(state.applicationAppearance)
        }
        .defaultPosition(.center)
        Settings {
            SettingsView(state: state)
                .ircApplicationAppearance(state.applicationAppearance)
        }
    }
}

extension IRCAppIcon {
    var image: NSImage {
        if let assetName, let image = NSImage(named: assetName) {
            return image
        }
        return NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
    }

    /// macOS has no alternate-icon API, so this swaps the Dock icon for as long as
    /// the app runs. Finder, and the Dock once the app quits, show the bundle icon.
    func applyToRunningApplication() {
        // nil hands the Dock tile back to the bundle icon.
        NSApp.applicationIconImage = assetName.flatMap { NSImage(named: $0) }
    }
}

/// Tags a sidebar row with the item it shows so AppKit-level mouse handling
/// can tell which row a click landed on. SwiftUI's List has no middle-click
/// gesture, and matching by row index would break whenever the sidebar's
/// sections change.
struct IRCSidebarRowMarker: NSViewRepresentable {
    let item: SidebarItem

    func makeNSView(context: Context) -> MarkerView {
        let view = MarkerView()
        view.item = item
        return view
    }

    func updateNSView(_ view: MarkerView, context: Context) {
        view.item = item
    }

    final class MarkerView: NSView {
        var item: SidebarItem?

        // Purely a tag; clicks belong to the row.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    /// The sidebar item whose row contains the event's location, if any.
    @MainActor
    static func item(at event: NSEvent) -> SidebarItem? {
        guard let window = event.window else { return nil }
        return item(in: window, at: event.locationInWindow)
    }

    @MainActor
    static func item(in window: NSWindow, at locationInWindow: NSPoint) -> SidebarItem? {
        guard let contentView = window.contentView,
              let frameView = contentView.superview else { return nil }
        var view = frameView.hitTest(locationInWindow)
        while let candidate = view, !(candidate is NSTableRowView) {
            view = candidate.superview
        }
        guard let rowView = view else { return nil }
        return marker(in: rowView)?.item
    }

    private static func marker(in view: NSView) -> MarkerView? {
        if let marker = view as? MarkerView { return marker }
        for subview in view.subviews {
            if let marker = marker(in: subview) { return marker }
        }
        return nil
    }
}

private struct MainWindowReader: NSViewRepresentable {
    let windowDidChange: (NSWindow?) -> Void

    func makeNSView(context: Context) -> WindowObservingView {
        WindowObservingView(windowDidChange: windowDidChange)
    }

    func updateNSView(_ nsView: WindowObservingView, context: Context) {
        nsView.windowDidChange = windowDidChange
        // Switching between built-in and custom themes rebuilds the toolbar,
        // and SwiftUI shows the window title again. Report the window once
        // that pass has finished so the caller can hide it again.
        DispatchQueue.main.async { [weak nsView] in
            guard let nsView, let window = nsView.window,
                  window.titleVisibility != .hidden else { return }
            nsView.windowDidChange(window)
        }
    }

    final class WindowObservingView: NSView {
        var windowDidChange: (NSWindow?) -> Void

        init(windowDidChange: @escaping (NSWindow?) -> Void) {
            self.windowDidChange = windowDidChange
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            windowDidChange(window)
        }
    }
}

private struct OpenAboutWindowButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("About Netsplit") {
            openWindow(id: AppSceneID.aboutWindow)
        }
    }
}

private struct OpenDCCFileTransfersWindowButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Show File Transfers") {
            openWindow(id: DCCFileTransferWindow.sceneID)
        }
    }
}
