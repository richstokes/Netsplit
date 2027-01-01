//
//  ContentView.swift
//  Netsplit
//

import AppKit
import OSLog
import SwiftUI

struct IRCTextMetrics: Equatable {
    let bodySize: CGFloat

    init(bodySize: Double = 16) {
        self.bodySize = CGFloat(bodySize)
    }

    var scale: CGFloat { bodySize / 16 }
    var layoutScale: CGFloat { min(max(scale, 0.8), 1.25) }

    func size(_ points: CGFloat) -> CGFloat {
        max(10, (points * scale).rounded(.toNearestOrAwayFromZero))
    }

    func spacing(_ points: CGFloat) -> CGFloat {
        (points * layoutScale).rounded(.toNearestOrAwayFromZero)
    }
}

private struct IRCTextMetricsKey: EnvironmentKey {
    static let defaultValue = IRCTextMetrics()
}

extension EnvironmentValues {
    var ircTextMetrics: IRCTextMetrics {
        get { self[IRCTextMetricsKey.self] }
        set { self[IRCTextMetricsKey.self] = newValue }
    }
}

struct ContentView: View {
    @ObservedObject var state: IRCAppState
    @Environment(\.openWindow) private var openWindow
    @State private var showAddServer = false
    @State private var editingProfile: ServerProfile?
    @State private var ignoresProfile: ServerProfile?
    @State private var profilePendingDeletion: ServerProfile?
    @State private var banListChannel: Conversation?
    @State private var dccFileOfferPresentationHostID = UUID()
    @StateObject private var previewExpansion = IRCMessagePreviewExpansionStore()
    @FocusState private var workspaceFocus: IRCWorkspaceFocus?

    private var textMetrics: IRCTextMetrics { IRCTextMetrics(bodySize: state.transcriptFontSize) }
    private var hasSelectedChannel: Bool {
        guard let selection = state.selection else { return false }
        if case .channel = selection { return true }
        return false
    }

    private var presentedDCCFileOffer: Binding<IRCDCCFileOffer?> {
        Binding(
            get: {
                guard state.dccFileOfferPresentationHostID == dccFileOfferPresentationHostID else {
                    return nil
                }
                return state.pendingDCCFileOffer
            },
            set: { _ in
                // Offer actions resolve the shared item explicitly. Ignoring
                // presentation-driven writes keeps an unresolved offer alive if
                // its host window closes and another main window must take over.
            }
        )
    }

    var body: some View {
        NavigationSplitView(columnVisibility: Binding(
            get: { state.showsServerChannelPane ? .all : .detailOnly },
            set: { state.showsServerChannelPane = $0 != .detailOnly }
        )) {
            SidebarView(
                state: state,
                showAddServer: $showAddServer,
                editingProfile: $editingProfile,
                ignoresProfile: $ignoresProfile,
                requestProfileDeletion: { profilePendingDeletion = $0 },
                workspaceFocus: $workspaceFocus
            )
                .navigationSplitViewColumnWidth(
                    min: textMetrics.spacing(218),
                    ideal: textMetrics.spacing(250),
                    max: textMetrics.spacing(340)
                )
        } detail: {
            Group {
                if state.selection == .connectionCenter || state.selection == nil {
                    ConnectionCenterView(
                        state: state,
                        showAddServer: $showAddServer,
                        editingProfile: $editingProfile,
                        ignoresProfile: $ignoresProfile,
                        requestProfileDeletion: { profilePendingDeletion = $0 }
                    )
                } else if let selection = state.selection {
                    ConversationView(
                        state: state,
                        selection: selection,
                        previewExpansion: previewExpansion,
                        workspaceFocus: $workspaceFocus
                    )
                }
            }
        }
        // Attach the toolbar to the split view, not the detail column. On
        // macOS 15, a detail-column toolbar plus the conversation inspector
        // makes SwiftUI insert a second tracking separator for the sidebar
        // divider ("splitViewSeparator-0i" alongside "-0"), and AppKit throws
        // "Cannot register more than one NSTrackingSeparatorToolbarItem that
        // tracks the same divider" as soon as a conversation opens.
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button { state.navigateBack() } label: {
                    Label("Back", systemImage: "chevron.left")
                }
                .disabled(!state.canNavigateBack)
                .help("Back (⌘[)")
                .accessibilityHint("Returns to the previously viewed conversation")

                Button { state.navigateForward() } label: {
                    Label("Forward", systemImage: "chevron.right")
                }
                .disabled(!state.canNavigateForward)
                .help("Forward (⌘])")
                .accessibilityHint("Moves to the next conversation in navigation history")
            }
            // The window title is hidden (see MainWindowReader), and it was
            // the only flexible element between the two groups. Without a
            // centered item the trailing buttons slide left next to Forward.
            ToolbarItem(placement: .principal) {
                Color.clear
                    .frame(width: 1, height: 1)
                    .accessibilityHidden(true)
            }
            // Liquid Glass gives every toolbar item a shared background, which
            // turns this 1pt spacer into a visible vertical sliver.
            .ircHidingSharedToolbarBackground()
            ToolbarItemGroup(placement: .primaryAction) {
                if state.selectedProfile != nil {
                    Button { state.requestChannelListing() } label: {
                        Label("Browse Channels…", systemImage: "list.bullet.rectangle")
                    }
                    .disabled(!state.canBrowseSelectedChannels)
                    .accessibilityHint("Shows the channel list for the selected server")
                }
                if hasSelectedChannel {
                    Button {
                        banListChannel = state.selectedChannel
                    } label: {
                        Label("Bans…", systemImage: "shield.slash")
                    }
                    .help("View and manage channel bans")
                    .accessibilityHint("Shows the ban list for the selected channel")

                    Toggle(isOn: Binding(
                        get: { state.showsMemberList },
                        set: { _ in state.toggleMemberList() }
                    )) {
                        Label("Members", systemImage: "sidebar.right")
                    }
                    .toggleStyle(.button)
                    .accessibilityLabel(state.showsMemberList ? "Hide Members" : "Show Members")
                    .help(state.showsMemberList ? "Hide member list" : "Show member list")
                }
            }
        }
        .ircWorkspaceTheme()
        .environment(\.ircTextMetrics, textMetrics)
        .onAppear {
            // Keep this scene action available after the last WindowGroup
            // instance closes so an incoming DCC offer can create a new host.
            state.registerDCCFileOfferPresentationRequest {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: AppSceneID.mainWindow)
            }
        }
        .background {
            DCCFileOfferPresentationWindowReader(
                didAttach: { isMainWindow in
                    state.registerDCCFileOfferPresentationHost(
                        dccFileOfferPresentationHostID,
                        preferAsActive: isMainWindow
                    )
                },
                didDetach: {
                    state.unregisterDCCFileOfferPresentationHost(
                        dccFileOfferPresentationHostID
                    )
                }
            )
        }
        .sheet(isPresented: $showAddServer) {
            ServerProfileEditor(state: state)
        }
        .sheet(item: $editingProfile) { profile in
            ServerProfileEditor(state: state, profileToEdit: profile)
        }
        .sheet(item: $ignoresProfile) { profile in
            IgnoredUsersView(state: state, profile: profile)
        }
        .sheet(item: $banListChannel) { channel in
            ChannelBanListView(state: state, channel: channel)
        }
        .sheet(isPresented: $state.isChannelBrowserPresented) {
            ChannelBrowser(state: state)
        }
        .sheet(isPresented: $state.isJumpPalettePresented, onDismiss: {
            state.jumpPaletteDidDismiss()
        }) {
            JumpPalette(state: state)
        }
        .sheet(item: $state.pendingIRCURLConnectionConfirmation) { confirmation in
            IRCURLConnectionConfirmationView(
                confirmation: confirmation,
                connect: { state.confirmIRCURLConnection(confirmation) },
                cancel: { state.cancelIRCURLConnection(confirmation) }
            )
        }
        .sheet(
            item: presentedDCCFileOffer,
            onDismiss: { state.dccFileOfferSheetDidDismiss() }
        ) { offer in
            DCCFileOfferView(
                offer: offer,
                saveLocation: state.automaticallySavesDCCFiles
                    ? state.dccDownloadDirectory.appendingPathComponent(
                        offer.request.filename,
                        isDirectory: false
                    ).dccDisplayPath
                    : "Choose a folder after accepting",
                accept: { authorizingRestrictedEndpoint in
                    acceptDCCFileOffer(
                        offer,
                        authorizingRestrictedEndpoint: authorizingRestrictedEndpoint
                    )
                },
                cancel: { state.cancelDCCFileOffer(offer) },
                ignoreUser: { state.ignoreDCCFileOfferSender(offer) }
            )
        }
        .alert(item: $state.keychainAccessIssue) { issue in
            Alert(
                title: Text(issue.title),
                message: Text(issue.message),
                dismissButton: .default(Text("OK"))
            )
        }
        .confirmationDialog(
            "Delete \(profilePendingDeletion?.name ?? "server profile")?",
            isPresented: Binding(
                get: { profilePendingDeletion != nil },
                set: { if !$0 { profilePendingDeletion = nil } }
            )
        ) {
            if let profilePendingDeletion {
                Button("Delete Server Profile", role: .destructive) {
                    state.delete(profilePendingDeletion)
                    self.profilePendingDeletion = nil
                }
            }
            Button("Cancel", role: .cancel) {
                profilePendingDeletion = nil
            }
        } message: {
            Text(
                "This removes the profile and its saved credentials. "
                    + "If it is connected, Netsplit will disconnect it first."
            )
        }
#if DEBUG
        .onChange(of: state.selection) { _, selection in
            TranscriptDebugLog.navigation("root-selection-changed", selection: selection)
        }
#endif
        .onChange(of: state.workspaceFocusRequest) { _, request in
            guard let request else { return }
            DispatchQueue.main.async {
                guard state.workspaceFocusRequest == request else { return }
                if case .composer(let selection) = request.target,
                   state.selection != selection { return }
                workspaceFocus = request.target
            }
        }
    }

    private func acceptDCCFileOffer(
        _ offer: IRCDCCFileOffer,
        authorizingRestrictedEndpoint: Bool
    ) {
        if state.automaticallySavesDCCFiles {
            guard state.acceptDCCFileOffer(
                offer,
                authorizingRestrictedEndpoint: authorizingRestrictedEndpoint
            ) else { return }
            openWindow(id: DCCFileTransferWindow.sceneID)
            return
        }

        let panel = NSOpenPanel()
        panel.title = "Choose Where to Save \(offer.request.filename)"
        panel.message = "Netsplit will save the file in the selected folder without replacing existing files."
        panel.prompt = "Save Here"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = state.dccDownloadDirectory
        panel.identifier = NSUserInterfaceItemIdentifier("Netsplit.DCCDownloadFolderPicker")
        panel.begin { response in
            guard response == .OK, let directory = panel.url,
                  state.acceptDCCFileOffer(
                    offer,
                    authorizingRestrictedEndpoint: authorizingRestrictedEndpoint,
                    downloadDirectory: directory
                  ) else { return }
            openWindow(id: DCCFileTransferWindow.sceneID)
        }
    }
}

private struct DCCFileOfferPresentationWindowReader: NSViewRepresentable {
    let didAttach: (Bool) -> Void
    let didDetach: () -> Void

    func makeNSView(context: Context) -> WindowObservationView {
        WindowObservationView(didAttach: didAttach, didDetach: didDetach)
    }

    func updateNSView(_ nsView: WindowObservationView, context: Context) {
        nsView.didAttach = didAttach
        nsView.didDetach = didDetach
    }

    final class WindowObservationView: NSView {
        var didAttach: (Bool) -> Void
        var didDetach: () -> Void
        private var observedWindow: NSWindow?
        private var didBecomeMainObserver: NSObjectProtocol?

        init(didAttach: @escaping (Bool) -> Void, didDetach: @escaping () -> Void) {
            self.didAttach = didAttach
            self.didDetach = didDetach
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit {
            let wasAttached = observedWindow != nil
            stopObservingWindow()
            if wasAttached { notifyDidDetach() }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window !== observedWindow else { return }
            if observedWindow != nil { notifyDidDetach() }
            stopObservingWindow()
            guard let window else { return }

            observedWindow = window
            didBecomeMainObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeMainNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                self?.notifyDidAttach(isMainWindow: true)
            }
            notifyDidAttach(isMainWindow: window.isMainWindow)
        }

        private func notifyDidAttach(isMainWindow: Bool) {
            let didAttach = didAttach
            // viewDidMoveToWindow can run inside an NSViewRepresentable update.
            // Defer ObservableObject mutations until SwiftUI finishes that pass.
            DispatchQueue.main.async {
                didAttach(isMainWindow)
            }
        }

        private func notifyDidDetach() {
            let didDetach = didDetach
            // Keep detach ordered with a deferred attach without publishing from
            // inside SwiftUI's view update.
            DispatchQueue.main.async {
                didDetach()
            }
        }

        private func stopObservingWindow() {
            if let didBecomeMainObserver {
                NotificationCenter.default.removeObserver(didBecomeMainObserver)
                self.didBecomeMainObserver = nil
            }
            observedWindow = nil
        }
    }
}

private struct DCCFileOfferView: View {
    let offer: IRCDCCFileOffer
    let saveLocation: String
    let accept: (Bool) -> Void
    let cancel: () -> Void
    let ignoreUser: () -> Void
    @State private var showsRestrictedEndpointConfirmation = false

    private var formattedSize: String {
        formattedByteCount(offer.request.size)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if showsRestrictedEndpointConfirmation {
                restrictedEndpointConfirmation
            } else {
                offerView
            }
        }
        .padding(24)
        .frame(width: 500)
        .interactiveDismissDisabled()
    }

    private var offerView: some View {
        Group {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.doc.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(Color.accentColor)
                Text("Accept file from \(offer.sender)?")
                    .font(.title2.weight(.semibold))
            }

            Text("Only accept files you expected. DCC senders choose the filename and network endpoint, and DCC does not provide end-to-end encryption.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 10) {
                detailRow("File", offer.request.filename)
                detailRow("Size", formattedSize)
                detailRow("From", offer.sender)
                detailRow("Network", offer.networkName)
                detailRow("Endpoint", offer.endpointLabel)
                detailRow(
                    "Connection",
                    offer.routesThroughSSH
                        ? "Through this network’s SSH tunnel"
                        : "Direct peer connection"
                )
                detailRow("Save to", saveLocation)
            }

            if !offer.routesThroughSSH {
                Label(
                    "A direct DCC connection can reveal your IP address to the sender.",
                    systemImage: "exclamationmark.shield"
                )
                .font(.caption)
                .foregroundStyle(.orange)
            }

            HStack {
                Button("Ignore User", role: .destructive, action: ignoreUser)
                    .help("Ignore messages, notices, and future file offers from \(offer.sender) on \(offer.networkName)")
                Spacer()
                Button("Cancel", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button("Accept") {
                    if offer.endpointSecurityAssessment.requiresExplicitConsent {
                        showsRestrictedEndpointConfirmation = true
                    } else {
                        accept(false)
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var restrictedEndpointConfirmation: some View {
        Group {
            HStack(spacing: 12) {
                Image(systemName: "network.badge.shield.half.filled")
                    .font(.system(size: 28))
                    .foregroundStyle(.orange)
                Text("Allow access to this endpoint?")
                    .font(.title2.weight(.semibold))
            }

            Text(restrictedEndpointWarning)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 10) {
                detailRow("Endpoint", offer.endpointLabel)
                detailRow(
                    "Connection from",
                    offer.routesThroughSSH ? "The configured SSH server" : "This Mac"
                )
                detailRow("File", offer.request.filename)
                detailRow("Claimed sender", offer.sender)
            }

            Label(
                "Continue only if you recognize both the sender and endpoint. IRC nicknames and DCC endpoints are not authenticated by DCC.",
                systemImage: "exclamationmark.triangle.fill"
            )
            .font(.caption)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button("Back") {
                    showsRestrictedEndpointConfirmation = false
                }
                Spacer()
                Button("Cancel", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button("Connect & Download", role: .destructive) {
                    accept(true)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var restrictedEndpointWarning: String {
        switch offer.endpointSecurityAssessment {
        case .publicInternet:
            return "This endpoint uses a public internet address."
        case .prohibited:
            return "This endpoint is not valid for a DCC file transfer."
        case .requiresExplicitConsent(.hostname):
            return offer.routesThroughSSH
                ? "The sender supplied a hostname. The SSH server will resolve it, and it could lead to a private service reachable from that server."
                : "The sender supplied a hostname. It could resolve to a private service reachable from this Mac."
        case .requiresExplicitConsent(.privateOrLocalAddress):
            return offer.routesThroughSSH
                ? "This address is private or local to the SSH server's network. Continuing lets this offer make a connection from that server."
                : "This address is private or local to this Mac's network. Continuing lets this offer make a connection from this Mac."
        case .requiresExplicitConsent(.specialUseAddress):
            return "This is a special-use network address rather than an ordinary public DCC endpoint."
        }
    }

    private func formattedByteCount(_ byteCount: UInt64) -> String {
        guard byteCount <= UInt64(Int64.max) else {
            return "\(byteCount.formatted()) bytes"
        }
        return ByteCountFormatter.string(
            fromByteCount: Int64(byteCount),
            countStyle: .file
        )
    }

    @ViewBuilder
    private func detailRow(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
            Text(value)
                .textSelection(.enabled)
        }
    }
}

private struct IRCURLConnectionConfirmationView: View {
    let confirmation: IRCAppState.IRCURLConnectionConfirmation
    let connect: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: confirmation.request.endpoint.useTLS ? "lock.shield.fill" : "network")
                    .font(.system(size: 28))
                    .foregroundStyle(confirmation.request.endpoint.useTLS ? Color.accentColor : Color.orange)
                Text("Connect to \(confirmation.endpointLabel)?")
                    .font(.title2.weight(.semibold))
            }

            Text("This server is not in your saved profiles. Connecting will share your configured nickname and real name with it.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            LabeledContent("Security") {
                Text(confirmation.request.endpoint.useTLS ? "TLS encrypted" : "Unencrypted")
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button("Connect", action: connect)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 440)
    }
}

private struct SidebarView: View {
    @ObservedObject var state: IRCAppState
    @Binding var showAddServer: Bool
    @Binding var editingProfile: ServerProfile?
    @Binding var ignoresProfile: ServerProfile?
    let requestProfileDeletion: (ServerProfile) -> Void
    @FocusState.Binding var workspaceFocus: IRCWorkspaceFocus?
    @State private var listSelection: SidebarItem?
    @State private var collapsedProfileIDs: Set<UUID> = []
    @Environment(\.ircTextMetrics) private var textMetrics

    var body: some View {
        List(selection: $listSelection) {
            Section {
                Label("Connections", systemImage: "bolt.horizontal.circle")
                    .labelStyle(.ircSidebar)
                    .font(.system(size: textMetrics.size(16), weight: .medium))
                    .padding(.vertical, textMetrics.spacing(2))
                    .tag(SidebarItem.connectionCenter)
            }

            ForEach(state.activeProfiles) { profile in
                Section {
                    ServerRow(
                        profile: profile,
                        state: state,
                        isCollapsible: state.activeProfiles.count > 1,
                        isCollapsed: collapsedProfileIDs.contains(profile.id)
                    ) {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            if collapsedProfileIDs.contains(profile.id) {
                                collapsedProfileIDs.remove(profile.id)
                            } else {
                                collapsedProfileIDs.insert(profile.id)
                            }
                        }
                    }
                        .tag(SidebarItem.server(profile.id))
                        .background(IRCSidebarRowMarker(item: .server(profile.id)))
                        .contextMenu {
                            serverContextMenu(for: profile)
                        }

                    if !collapsedProfileIDs.contains(profile.id) {
                        ForEach(state.channels(for: profile)) { channel in
                            SidebarChannelLabel(
                                channel: channel,
                                isFavorite: state.isFavorite(channel),
                                isMuted: state.isMuted(channel),
                                isSelected: listSelection == .channel(channel.id)
                            )
                                .accessibilityElement(children: .combine)
                                .accessibilityLabel(channel.name)
                                .accessibilityValue(channelAccessibilityValue(channel))
                                .tag(SidebarItem.channel(channel.id))
                                .background(IRCSidebarRowMarker(item: .channel(channel.id)))
                                .simultaneousGesture(TapGesture().onEnded {
                                    state.selectFromSidebar(.channel(channel.id))
                                })
                                .contextMenu {
                                    Button(state.isFavorite(channel) ? "Unfavorite" : "Favorite", systemImage: state.isFavorite(channel) ? "star.slash" : "star") {
                                        state.toggleFavorite(channel)
                                    }
                                    Button(state.isMuted(channel) ? "Unmute Channel" : "Mute Channel", systemImage: state.isMuted(channel) ? "bell" : "bell.slash") {
                                        if state.isMuted(channel) {
                                            state.unmute(channel)
                                        } else {
                                            state.mute(channel)
                                        }
                                    }
                                    Divider()
                                    Button("Leave Channel", systemImage: "rectangle.portrait.and.arrow.right") {
                                        state.leave(channel)
                                    }
                                }
                        }

                        ForEach(state.directMessages(for: profile)) { message in
                            HStack(spacing: 6) {
                                Label(message.name, systemImage: "person.crop.circle")
                                    .labelStyle(.ircSidebar)
                                Spacer(minLength: 0)
                                if state.isMuted(message) {
                                    Image(systemName: "bell.slash.fill")
                                        .font(.system(size: textMetrics.size(10)))
                                        .foregroundStyle(.tertiary)
                                        .accessibilityHidden(true)
                                }
                                if state.isFavoriteDirectMessage(message) {
                                    Image(systemName: "star.fill")
                                        .font(.system(size: textMetrics.size(10)))
                                        .foregroundStyle(.tertiary)
                                        .accessibilityHidden(true)
                                }
                            }
                                .foregroundStyle(
                                    message.hasUnread || listSelection == .directMessage(message.id)
                                        ? Color.primary
                                        : Color.secondary
                                )
                                .font(.system(size: textMetrics.size(15), weight: message.hasUnread ? .semibold : .regular))
                                .padding(.vertical, textMetrics.spacing(1.5))
                                .tag(SidebarItem.directMessage(message.id))
                                .background(IRCSidebarRowMarker(item: .directMessage(message.id)))
                                .accessibilityValue(directMessageAccessibilityValue(message))
                                .contextMenu {
                                    Button(state.isFavoriteDirectMessage(message) ? "Unfavorite" : "Favorite", systemImage: state.isFavoriteDirectMessage(message) ? "star.slash" : "star") {
                                        state.toggleFavoriteDirectMessage(message)
                                    }
                                    Button(state.isMuted(message) ? "Unmute Conversation" : "Mute Conversation", systemImage: state.isMuted(message) ? "bell" : "bell.slash") {
                                        if state.isMuted(message) {
                                            state.unmute(message)
                                        } else {
                                            state.mute(message)
                                        }
                                    }
                                    Divider()
                                    Button("Ignore \(message.name) and Close", systemImage: "person.slash") {
                                        state.ignoreAndClose(message)
                                    }
                                    Button("Close Conversation", systemImage: "xmark") {
                                        state.close(message)
                                    }
                                }
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .ircSidebarBackground()
        .focused($workspaceFocus, equals: .sidebar)
        .accessibilityLabel("Servers and conversations")
        .accessibilityHint("Use the arrow keys to choose a server or conversation")
        .onAppear { listSelection = state.selection }
        .onChange(of: listSelection) { _, newSelection in
#if DEBUG
            TranscriptDebugLog.navigation("sidebar-binding-changed", selection: newSelection)
#endif
            DispatchQueue.main.async {
                guard listSelection == newSelection,
                      state.selection != newSelection else { return }
#if DEBUG
                TranscriptDebugLog.navigation("sidebar-selection-applying", selection: newSelection)
#endif
                state.selectFromSidebar(newSelection)
            }
        }
        .onChange(of: state.selection) { _, newSelection in
            if listSelection != newSelection { listSelection = newSelection }
            if let selectedProfileID = state.selectedProfile?.id {
                collapsedProfileIDs.remove(selectedProfileID)
            }
        }
        .onChange(of: state.activeProfiles.map(\.id)) { _, activeProfileIDs in
            if activeProfileIDs.count <= 1 {
                collapsedProfileIDs.removeAll()
            } else {
                collapsedProfileIDs.formIntersection(activeProfileIDs)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 10) {
                Button { showAddServer = true } label: { Image(systemName: "plus") }
                    .buttonStyle(.borderless)
                    .help("Add Server…")
                    .accessibilityLabel("Add Server")
                    .accessibilityHint("Opens the new server profile form")
                Button { state.showConnections() } label: { Image(systemName: "bolt.horizontal.circle") }
                    .buttonStyle(.borderless)
                    .help("Manage connections")
                    .accessibilityLabel("Manage connections")
                    .accessibilityHint("Shows server profiles and connection controls")
                Spacer()
                Text("\(state.activeProfiles.count) active")
                    .font(.system(size: textMetrics.size(11), weight: .medium))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("\(state.activeProfiles.count) active server profiles")
            }
            .font(.system(size: textMetrics.size(13)))
            .padding(.horizontal, textMetrics.spacing(13))
            .frame(height: textMetrics.spacing(38))
            .ircBarBackground()
        }
    }

    @ViewBuilder
    private func serverContextMenu(for profile: ServerProfile) -> some View {
        Button("Browse Channels…", systemImage: "list.bullet.rectangle") {
            state.requestChannelListing(for: profile)
        }
        .disabled(!state.canBrowseChannels(for: profile))

        Button("Mark All as Read", systemImage: "checkmark.circle") {
            state.markAllRead(for: profile)
        }
        .disabled(!state.hasUnreadActivity(for: profile))

        if !state.ignoredNicknames(for: profile).isEmpty {
            Button("Show Ignores…", systemImage: "person.slash") {
                ignoresProfile = profile
            }
        }

        Divider()

        if !state.isOneOffServer(profile) {
            Button("Edit Profile…", systemImage: "pencil") {
                editingProfile = profile
            }
            Divider()
        }
        Button(reconnectActionLabel(for: profile), systemImage: "arrow.clockwise") {
            state.reconnect(profile)
        }
        Button(
            state.isWaitingToReconnect(profile) ? "Stop Reconnecting" : "Disconnect",
            systemImage: state.isWaitingToReconnect(profile) ? "xmark.circle" : "bolt.slash"
        ) {
            state.disconnect(profile)
        }
        if !state.isOneOffServer(profile) {
            Divider()
            Button(role: .destructive) {
                requestProfileDeletion(profile)
            } label: {
                Label("Delete Server Profile", systemImage: "trash")
            }
        }
    }

    private func reconnectActionLabel(for profile: ServerProfile) -> String {
        if state.isWaitingToReconnect(profile) { return "Retry Now" }
        if case .failed = state.status(for: profile) { return "Retry Now" }
        return "Reconnect"
    }

    private func channelAccessibilityValue(_ channel: Conversation) -> String {
        var values: [String] = []
        values.append(channel.hasUnread ? "Unread messages" : "No unread messages")
        if channel.hasMention { values.append("Mentioned you") }
        if state.isFavorite(channel) { values.append("Favorite") }
        if state.isMuted(channel) { values.append("Muted") }
        return values.joined(separator: ", ")
    }

    private func directMessageAccessibilityValue(_ message: Conversation) -> String {
        var values = [message.hasUnread ? "Unread messages" : "No unread messages"]
        if state.isFavoriteDirectMessage(message) { values.append("Favorite") }
        if state.isMuted(message) { values.append("Muted") }
        return values.joined(separator: ", ")
    }
}

private struct IgnoredUsersView: View {
    @ObservedObject var state: IRCAppState
    let profile: ServerProfile
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ircTextMetrics) private var textMetrics
    @State private var confirmsRemovingAll = false

    private var ignoredNicknames: [String] {
        state.ignoredNicknames(for: profile)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: textMetrics.spacing(4)) {
                    Text("Ignored Users")
                        .font(.system(size: textMetrics.size(22), weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text(profile.name)
                        .font(.system(size: textMetrics.size(14)))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(ignoredNicknames.count)")
                    .font(.system(size: textMetrics.size(12), weight: .medium, design: .monospaced))
                    .padding(.horizontal, textMetrics.spacing(8))
                    .padding(.vertical, textMetrics.spacing(4))
                    .ircBadgeStyle()
                    .accessibilityLabel("\(ignoredNicknames.count) ignored users")
            }
            .padding(textMetrics.spacing(20))

            Divider()

            Group {
                if ignoredNicknames.isEmpty {
                    ContentUnavailableView(
                        "No Ignored Users",
                        systemImage: "person.crop.circle.badge.checkmark",
                        description: Text("Messages and notices from everyone on \(profile.name) are visible.")
                    )
                } else {
                    List(ignoredNicknames, id: \.self) { nickname in
                        HStack(spacing: textMetrics.spacing(12)) {
                            Image(systemName: "person.crop.circle.badge.xmark")
                                .font(.system(size: textMetrics.size(17)))
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                            Text(nickname)
                                .font(.system(size: textMetrics.size(14)))
                                .textSelection(.enabled)
                            Spacer(minLength: textMetrics.spacing(16))
                            Button("Stop Ignoring \(nickname)", systemImage: "trash") {
                                state.unignore(nickname, from: .server(profile.id))
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .help("Stop ignoring \(nickname)")
                        }
                        .padding(.vertical, textMetrics.spacing(4))
                        .contextMenu {
                            Button("Stop Ignoring \(nickname)", systemImage: "person") {
                                state.unignore(nickname, from: .server(profile.id))
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            HStack {
                if !ignoredNicknames.isEmpty {
                    Button("Remove All…", role: .destructive) {
                        confirmsRemovingAll = true
                    }
                }
                Spacer()
                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(textMetrics.spacing(16))
        }
        .frame(minWidth: textMetrics.spacing(460), minHeight: textMetrics.spacing(330))
        .confirmationDialog(
            "Stop ignoring everyone on \(profile.name)?",
            isPresented: $confirmsRemovingAll
        ) {
            Button("Stop Ignoring All", role: .destructive) {
                state.removeAllIgnores(for: profile)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Messages and notices from these users will become visible again.")
        }
    }
}

private struct SidebarChannelLabel: View {
    let channel: Conversation
    let isFavorite: Bool
    let isMuted: Bool
    /// The open conversation is always read, so without this it would take the
    /// dimmed "nothing new" color and be the hardest row to find.
    let isSelected: Bool

    @Environment(\.ircTextMetrics) private var textMetrics
    @Environment(\.ircThemePalette) private var themePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPulseDimmed = false

    private var accent: Color { themePalette?.accent ?? Color.accentColor }

    var body: some View {
        HStack(spacing: 6) {
            Label(
                channel.name,
                systemImage: channel.hasMention
                    ? "at.circle.fill"
                    : (channel.hasUnread ? "number.circle.fill" : "number.circle")
            )
            .labelStyle(.ircSidebar)
            .opacity(isPulseDimmed ? 0.42 : 1)

            Spacer(minLength: 0)

            if isMuted {
                Image(systemName: "bell.slash.fill")
                    .font(.system(size: textMetrics.size(10)))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }

            if isFavorite {
                Image(systemName: "star.fill")
                    .font(.system(size: textMetrics.size(10)))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(
            channel.hasMention
                ? accent
                : (channel.hasUnread || isSelected ? Color.primary : Color.secondary)
        )
        .font(.system(size: textMetrics.size(15), weight: channel.hasUnread ? .semibold : .regular))
        .padding(.vertical, textMetrics.spacing(1.5))
        .task(id: channel.hasMention ? channel.mentionRevision : nil) {
            await pulseMention()
        }
    }

    @MainActor
    private func pulseMention() async {
        isPulseDimmed = false
        guard channel.hasMention, !reduceMotion else { return }

        for _ in 0..<3 {
            withAnimation(.easeInOut(duration: 0.5)) {
                isPulseDimmed = true
            }
            do {
                try await Task.sleep(nanoseconds: 500_000_000)
            } catch {
                return
            }
            withAnimation(.easeInOut(duration: 0.5)) {
                isPulseDimmed = false
            }
            do {
                try await Task.sleep(nanoseconds: 500_000_000)
            } catch {
                return
            }
        }
    }
}

/// One row per network: it is both the group heading for the conversations
/// below it and the selectable item that opens the server's own transcript.
private struct ServerRow: View {
    let profile: ServerProfile
    @ObservedObject var state: IRCAppState
    let isCollapsible: Bool
    let isCollapsed: Bool
    let onToggle: () -> Void
    @Environment(\.ircTextMetrics) private var textMetrics
    @Environment(\.ircThemePalette) private var themePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isInvitePulseDimmed = false

    private var unreadInviteCount: Int {
        state.unreadInviteCount(for: profile)
    }

    private var statusText: String {
        if state.isAutomaticReconnectPaused(profile) { return "Reconnect paused" }
        if state.isWaitingToReconnect(profile) { return "Reconnecting" }
        return state.status(for: profile).label
    }

    private var statusTint: Color {
        state.isAutomaticReconnectPaused(profile) ? .orange : state.status(for: profile).tint
    }

    /// The green dot already says "connected"; the line of text is kept for
    /// the states that need explaining.
    private var showsStatusText: Bool {
        state.status(for: profile) != .online
            || state.isAutomaticReconnectPaused(profile)
            || state.isWaitingToReconnect(profile)
    }

    private var accent: Color { themePalette?.accent ?? Color.accentColor }

    var body: some View {
        HStack(spacing: 9) {
            HStack(spacing: 9) {
                Image(systemName: state.status(for: profile) == .online ? "circle.inset.filled" : "circle")
                    .font(.system(size: textMetrics.size(12)))
                    .foregroundStyle(statusTint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.name)
                        .font(.system(size: textMetrics.size(14), weight: .semibold))
                        .lineLimit(1)
                    if showsStatusText {
                        Text(statusText)
                            .font(.system(size: textMetrics.size(11)))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(profile.name) server")
            .accessibilityValue(accessibilityValue)

            Spacer(minLength: 0)

            if unreadInviteCount > 0 {
                Image(systemName: "envelope.badge.fill")
                    .font(.system(size: textMetrics.size(13), weight: .semibold))
                    .foregroundStyle(accent)
                    .opacity(isInvitePulseDimmed ? 0.35 : 1)
                    .accessibilityHidden(true)
            }

            if isCollapsible {
                if isCollapsed, let indicator = activity.indicator {
                    Image(systemName: indicator == .mention ? "at.circle.fill" : "circle.fill")
                        .font(.system(size: textMetrics.size(indicator == .mention ? 10 : 7), weight: .semibold))
                        .foregroundStyle(indicator == .mention ? accent : Color.primary)
                        .accessibilityHidden(true)
                }
                Button(action: onToggle) {
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: textMetrics.size(9), weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: textMetrics.spacing(16), height: textMetrics.spacing(16))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isCollapsed ? "Show conversations" : "Hide conversations")
                .accessibilityLabel("\(profile.name) conversations")
                .accessibilityValue(disclosureAccessibilityValue)
                .accessibilityHint(isCollapsed ? "Shows this server's conversations" : "Hides this server's conversations")
            }
        }
        .padding(.vertical, textMetrics.spacing(2))
        .help(profile.hostname)
        .task(id: unreadInviteCount > 0 ? unreadInviteCount : nil) {
            await pulseInvite()
        }
    }

    private var activity: IRCServerActivity {
        state.activity(for: profile)
    }

    private var accessibilityValue: String {
        guard unreadInviteCount > 0 else { return statusText }
        let invitations = unreadInviteCount == 1 ? "channel invitation" : "channel invitations"
        return "\(statusText), \(unreadInviteCount) unread \(invitations)"
    }

    private var disclosureAccessibilityValue: String {
        let disclosureState = isCollapsed ? "Collapsed" : "Expanded"
        guard isCollapsed, let activityDescription = activity.accessibilityDescription else {
            return disclosureState
        }
        return "\(disclosureState), \(activityDescription)"
    }

    @MainActor
    private func pulseInvite() async {
        isInvitePulseDimmed = false
        guard unreadInviteCount > 0, !reduceMotion else { return }

        for _ in 0..<3 {
            withAnimation(.easeInOut(duration: 0.5)) {
                isInvitePulseDimmed = true
            }
            do {
                try await Task.sleep(nanoseconds: 500_000_000)
            } catch {
                return
            }
            withAnimation(.easeInOut(duration: 0.5)) {
                isInvitePulseDimmed = false
            }
            do {
                try await Task.sleep(nanoseconds: 500_000_000)
            } catch {
                return
            }
        }
    }
}

private struct ConnectionCenterView: View {
    @ObservedObject var state: IRCAppState
    @Binding var showAddServer: Bool
    @Binding var editingProfile: ServerProfile?
    @Binding var ignoresProfile: ServerProfile?
    let requestProfileDeletion: (ServerProfile) -> Void

    @Environment(\.ircTextMetrics) private var textMetrics

    private var presentation: IRCConnectionPresentation {
        state.applicationAppearance.connectionPresentation
    }

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: textMetrics.spacing(330), maximum: textMetrics.spacing(480)), spacing: 18)]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(presentation.title, systemImage: "bolt.horizontal.circle.fill")
                            .font(.system(
                                size: textMetrics.size(30),
                                weight: .bold,
                                design: presentation.fontDesign
                            ))
                            .foregroundStyle(.tint)
                            .accessibilityAddTraits(.isHeader)
                        Text(presentation.description)
                            .font(.system(
                                size: textMetrics.size(15),
                                design: presentation.fontDesign
                            ))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button("Add Server…", systemImage: "plus") { showAddServer = true }
                        .buttonStyle(.borderedProminent)
                        .controlSize(textMetrics.scale > 1.15 ? .large : .regular)
                }

                let profiles = IRCServerOrdering.alphabetically(state.storedProfiles)
                let activeProfiles = profiles.filter { state.isActive($0) }
                let idleProfiles = profiles.filter { !state.isActive($0) }

                if !activeProfiles.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        sectionTitle("Active")
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                            ForEach(activeProfiles) { profile in
                                ServerProfileCard(
                                    profile: profile,
                                    state: state,
                                    editingProfile: $editingProfile,
                                    ignoresProfile: $ignoresProfile,
                                    requestProfileDeletion: requestProfileDeletion
                                )
                            }
                        }
                    }
                }

                if !idleProfiles.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        sectionTitle(activeProfiles.isEmpty ? "Server Profiles" : "Other Profiles")
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                            ForEach(idleProfiles) { profile in
                                ServerProfileTile(
                                    profile: profile,
                                    state: state,
                                    editingProfile: $editingProfile,
                                    ignoresProfile: $ignoresProfile,
                                    requestProfileDeletion: requestProfileDeletion
                                )
                            }
                        }
                    }
                }
            }
            .padding(textMetrics.spacing(32))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .ircWindowBackground()
    }

    private func sectionTitle(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.system(size: textMetrics.size(20), weight: .semibold))
            .accessibilityAddTraits(.isHeader)
    }
}

private struct ServerProfileCard: View {
    let profile: ServerProfile
    @ObservedObject var state: IRCAppState
    @Binding var editingProfile: ServerProfile?
    @Binding var ignoresProfile: ServerProfile?
    let requestProfileDeletion: (ServerProfile) -> Void
    @Environment(\.ircTextMetrics) private var textMetrics
    @Environment(\.ircThemePalette) private var themePalette

    private var statusText: String {
        if state.isAutomaticReconnectPaused(profile) { return "Reconnect paused" }
        if state.isWaitingToReconnect(profile) { return "Reconnecting" }
        if state.status(for: profile) == .connecting {
            return state.applicationAppearance.connectionPresentation.connectingLabel
        }
        return state.isActive(profile) ? state.status(for: profile).label : "Ready"
    }

    private var statusFontDesign: Font.Design {
        state.status(for: profile) == .connecting
            ? state.applicationAppearance.connectionPresentation.fontDesign
            : .default
    }

    private var statusTint: Color {
        if state.isAutomaticReconnectPaused(profile) { return .orange }
        return state.isActive(profile) ? state.status(for: profile).tint : .secondary
    }

    private var offersRetryNow: Bool {
        if state.isWaitingToReconnect(profile) { return true }
        if case .failed = state.status(for: profile) { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: textMetrics.spacing(16)) {
            HStack(alignment: .top) {
                ServerProfileIcon(profile: profile, glyphSize: 20, side: 36, cornerRadius: 10)
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.name)
                        .font(.system(size: textMetrics.size(17), weight: .semibold))
                        .lineLimit(1)
                    Text(profile.hostname)
                        .font(.system(size: textMetrics.size(12)))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Label(statusText, systemImage: "circle.fill")
                    .font(.system(
                        size: textMetrics.size(11),
                        weight: .medium,
                        design: statusFontDesign
                    ))
                    .foregroundStyle(statusTint)
                    .labelStyle(.titleAndIcon)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(statusTint.opacity(0.1), in: Capsule())
                    .lineLimit(1)
            }

            VStack(alignment: .leading, spacing: textMetrics.spacing(7)) {
                ServerProfileDetailRow(systemImage: profile.useTLS ? "lock.fill" : "exclamationmark.triangle") {
                    HStack(spacing: 6) {
                        Text(profile.skipsCertificateVerification ? "TLS, certificate not verified" : profile.useTLS ? "TLS encrypted" : "Plain-text IRC")
                        Text(verbatim: "· Port \(profile.port)")
                    }
                }
                .lineLimit(1)
                if let nickname = profile.nicknameOverride, !nickname.isEmpty {
                    ServerProfileFieldRow(
                        title: "Nickname:",
                        value: nickname,
                        systemImage: "person.crop.circle"
                    )
                    .lineLimit(1)
                } else {
                    ServerProfileDetailPlaceholder()
                }
                if let realName = profile.realNameOverride, !realName.isEmpty {
                    ServerProfileFieldRow(
                        title: "Real name:",
                        value: realName,
                        systemImage: "person.text.rectangle"
                    )
                    .lineLimit(1)
                } else {
                    ServerProfileDetailPlaceholder()
                }
                if profile.useSSHTunnel == true, let sshHostname = profile.sshHostname {
                    ServerProfileDetailRow(systemImage: "point.3.connected.trianglepath.dotted") {
                        Text(verbatim: "SSH via \(sshHostname):\(profile.sshPort ?? 22)")
                    }
                    .lineLimit(1)
                } else {
                    ServerProfileDetailPlaceholder()
                }
            }
            .font(.system(size: textMetrics.size(12)))
            .foregroundStyle(.secondary)

            Divider()
                .ircDivider()

            HStack {
                Spacer()
                Button("Edit…") { editingProfile = profile }
                    .buttonStyle(.bordered)
                if state.isActive(profile) {
                    if offersRetryNow {
                        Button("Retry Now") { state.reconnect(profile) }
                            .buttonStyle(.borderedProminent)
                        Button(
                            state.isWaitingToReconnect(profile)
                                ? "Stop Reconnecting"
                                : "Disconnect"
                        ) {
                            state.disconnect(profile)
                        }
                        .buttonStyle(.bordered)
                    } else {
                        Button("Disconnect") { state.toggleConnection(for: profile) }
                            .buttonStyle(.bordered)
                    }
                } else {
                    Button("Connect") { state.toggleConnection(for: profile) }
                        .buttonStyle(.borderedProminent)
                }
            }
            .controlSize(textMetrics.scale > 1.15 ? .large : .regular)
        }
        .padding(textMetrics.spacing(18))
        .frame(maxWidth: .infinity, minHeight: textMetrics.spacing(168), alignment: .topLeading)
        .ircControlBackground(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            if let themePalette {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(themePalette.border, lineWidth: 1)
            } else {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            }
        }
        .shadow(color: .black.opacity(0.06), radius: 8, y: 3)
        .contextMenu {
            ServerProfileContextMenu(
                profile: profile,
                state: state,
                editingProfile: $editingProfile,
                ignoresProfile: $ignoresProfile,
                requestProfileDeletion: requestProfileDeletion
            )
        }
    }
}

/// A profile that is not connected: one line with its actions, so a long list
/// of presets stays out of the way of the networks in use.
private struct ServerProfileTile: View {
    let profile: ServerProfile
    @ObservedObject var state: IRCAppState
    @Binding var editingProfile: ServerProfile?
    @Binding var ignoresProfile: ServerProfile?
    let requestProfileDeletion: (ServerProfile) -> Void
    @Environment(\.ircTextMetrics) private var textMetrics
    @Environment(\.ircThemePalette) private var themePalette

    private var securityDescription: String {
        if profile.skipsCertificateVerification { return "TLS, certificate not verified" }
        return profile.useTLS ? "TLS encrypted" : "Plain-text IRC"
    }

    /// TLS is the norm, so only the exceptions get a warning mark. The tile is
    /// too narrow to spell them out; the tooltip does.
    private var warnsAboutSecurity: Bool {
        !profile.useTLS || profile.skipsCertificateVerification
    }

    private var summary: String {
        var parts = [profile.hostname, securityDescription, "Port \(profile.port)"]
        if profile.useSSHTunnel == true, let sshHostname = profile.sshHostname {
            parts.append("SSH via \(sshHostname):\(profile.sshPort ?? 22)")
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: textMetrics.spacing(12)) {
            HStack(spacing: textMetrics.spacing(12)) {
                ServerProfileIcon(profile: profile, glyphSize: 15, side: 30, cornerRadius: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text(profile.name)
                        .font(.system(size: textMetrics.size(14), weight: .semibold))
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        if warnsAboutSecurity {
                            Image(systemName: "exclamationmark.triangle")
                                .accessibilityHidden(true)
                        }
                        Text(verbatim: profile.hostname)
                            .lineLimit(1)
                    }
                    .font(.system(size: textMetrics.size(11)))
                    .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(profile.name)
            .accessibilityValue(summary)

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                Button("Edit…") { editingProfile = profile }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Edit \(profile.name)")
                Button("Connect") { state.toggleConnection(for: profile) }
                    .buttonStyle(.borderedProminent)
                    .accessibilityLabel("Connect to \(profile.name)")
            }
            .controlSize(textMetrics.scale > 1.15 ? .large : .regular)
            .fixedSize()
        }
        .padding(.horizontal, textMetrics.spacing(14))
        .padding(.vertical, textMetrics.spacing(10))
        .frame(maxWidth: .infinity, alignment: .leading)
        .ircControlBackground(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            if let themePalette {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(themePalette.border, lineWidth: 1)
            } else {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            }
        }
        .help(summary)
        .contextMenu {
            ServerProfileContextMenu(
                profile: profile,
                state: state,
                editingProfile: $editingProfile,
                ignoresProfile: $ignoresProfile,
                requestProfileDeletion: requestProfileDeletion
            )
        }
    }
}

private struct ServerProfileIcon: View {
    let profile: ServerProfile
    let glyphSize: CGFloat
    let side: CGFloat
    let cornerRadius: CGFloat
    @Environment(\.ircTextMetrics) private var textMetrics
    @Environment(\.ircThemePalette) private var themePalette

    var body: some View {
        let accent = themePalette?.accent ?? Color.accentColor
        Image(systemName: profile.useTLS ? "lock.shield.fill" : "network")
            .font(.system(size: textMetrics.size(glyphSize), weight: .medium))
            .foregroundStyle(profile.useTLS ? accent : Color.secondary)
            .frame(width: textMetrics.spacing(side), height: textMetrics.spacing(side))
            .background(
                accent.opacity(profile.useTLS ? 0.12 : 0.06),
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
            .accessibilityHidden(true)
    }
}

private struct ServerProfileContextMenu: View {
    let profile: ServerProfile
    @ObservedObject var state: IRCAppState
    @Binding var editingProfile: ServerProfile?
    @Binding var ignoresProfile: ServerProfile?
    let requestProfileDeletion: (ServerProfile) -> Void

    var body: some View {
        Button("Edit Profile…", systemImage: "pencil") {
            editingProfile = profile
        }
        if !state.ignoredNicknames(for: profile).isEmpty {
            Button("Show Ignores…", systemImage: "person.slash") {
                ignoresProfile = profile
            }
        }
        if profile.isBuiltIn && profile.isPresetModified == true {
            Button("Restore Default Profile", systemImage: "arrow.counterclockwise") {
                state.restorePreset(profile)
            }
        }
        Divider()
        Button(role: .destructive) {
            requestProfileDeletion(profile)
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }
}

private struct ServerProfileDetailRow<Content: View>: View {
    let systemImage: String
    @ViewBuilder let content: Content
    @Environment(\.ircTextMetrics) private var textMetrics

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .frame(width: textMetrics.spacing(16), alignment: .center)
                .accessibilityHidden(true)
            content
        }
    }
}

private struct ServerProfileFieldRow: View {
    let title: LocalizedStringKey
    let value: String
    let systemImage: String

    var body: some View {
        ServerProfileDetailRow(systemImage: systemImage) {
            HStack(spacing: 4) {
                // Sized by the longest label rather than a fixed width, so the
                // values line up at any text size without clipping a label.
                ZStack(alignment: .trailing) {
                    Text("Real name:")
                        .hidden()
                        .accessibilityHidden(true)
                    Text(title)
                }
                Text(verbatim: value)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ServerProfileDetailPlaceholder: View {
    var body: some View {
        Label("Profile detail", systemImage: "circle")
            .hidden()
            .accessibilityHidden(true)
    }
}

private struct ConversationView: View {
    @ObservedObject var state: IRCAppState
    let selection: SidebarItem
    let previewExpansion: IRCMessagePreviewExpansionStore
    @FocusState.Binding var workspaceFocus: IRCWorkspaceFocus?
    @State private var draft = ""
    @State private var tabCompletion: RecipientTabCompletion?
    @State private var commandCompletion: CommandTabCompletion?
    @State private var pendingURL: PendingURL?
    @State private var showsTopic = false
    @State private var composerTextHeight: CGFloat = 18
    @State private var topicBarHeight: CGFloat?
    @Environment(\.ircTextMetrics) private var textMetrics

    private var title: String { state.title(for: selection) }
    private var subtitle: String { state.subtitle(for: selection) }
    private var isChannel: Bool { if case .channel = selection { return true }; return false }
    private var channelTopic: String? { state.topic(for: selection) }
    private var memberListPresentation: Binding<Bool> {
        Binding(
            get: { isChannel && state.showsMemberList },
            set: { isPresented in
                // The toolbar/menu owns opening. Ignore a restored `true`
                // from a newly materialized inspector so switching contexts
                // cannot silently override the user's hidden preference. An
                // outgoing inspector can also report its dismissal after the
                // selection has changed; that is not a user preference change.
                guard state.selection == selection,
                      isChannel,
                      !isPresented,
                      state.showsMemberList else { return }
                state.showsMemberList = false
            }
        )
    }

    /// The header above the transcript: icon, conversation name, network, and
    /// the channel topic (when one is set). Hidden by the "Hide Topic Bar"
    /// preference.
    @ViewBuilder
    private var topicBar: some View {
        HStack(spacing: textMetrics.spacing(13)) {
            Image(systemName: selection.icon)
                .font(.system(size: textMetrics.size(17), weight: .semibold))
                .foregroundStyle(.tint)
                .frame(width: textMetrics.spacing(34), height: textMetrics.spacing(34))
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: textMetrics.size(18), weight: .semibold))
                HStack(spacing: textMetrics.spacing(5)) {
                    Text(subtitle)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    if let channelTopic {
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Button {
                            showsTopic.toggle()
                        } label: {
                            HStack(spacing: textMetrics.spacing(4)) {
                                Text(IRCMessageTextRenderer.plainText(channelTopic))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: textMetrics.size(8), weight: .semibold))
                            }
                        }
                        .buttonStyle(.plain)
                        .layoutPriority(-1)
                        .help("View the full channel topic")
                        .accessibilityLabel("View channel topic")
                        .accessibilityValue(IRCMessageTextRenderer.plainText(channelTopic))
                        .popover(isPresented: $showsTopic, arrowEdge: .bottom) {
                            ChannelTopicPopover(
                                topic: channelTopic,
                                channelTypes: state.channelTypes(for: selection),
                                rendersIRCFormatting: state.rendersIRCFormatting
                            )
                        }
                    }
                }
                .font(.system(size: textMetrics.size(12)))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, textMetrics.spacing(22))
        .padding(.vertical, textMetrics.spacing(13))
        .ircBarBackground()
        // The member list header matches this height so both dividers form
        // one continuous line across the window.
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { topicBarHeight = $0 }

        Divider()
            .ircDivider()
    }

    var body: some View {
        VStack(spacing: 0) {
            if state.showsTopicBar {
                topicBar
            }

            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    // Keep this identity stable across selections. The native
                    // transcript swaps hidden content in place after measuring
                    // it; rebuilding here can expose AppKit's settling frames.
                    ConversationTranscript(
                        state: state,
                        selection: selection,
                        chatFont: state.chatFont,
                        usesColoredNicknames: state.usesColoredNicknames,
                        usesMonospacedServerMessages: state.usesMonospacedServerMessages,
                        rendersIRCFormatting: state.rendersIRCFormatting,
                        automaticallyPreviewsLinks: state.automaticallyPreviewsLinks,
                        automaticallyPreviewsImages: state.automaticallyPreviewsImages,
                        messageSpacing: state.messageSpacing,
                        channelEventVisibility: state.channelEventVisibility,
                        previewExpansion: previewExpansion
                    )
                    HStack(alignment: .bottom, spacing: 12) {
                        // With the emoji option on, the composer follows the
                        // layout requested in issue 17: both buttons sit inside
                        // the field. Off keeps the original layout untouched.
                        HStack(alignment: .bottom, spacing: textMetrics.spacing(6)) {
                            ZStack(alignment: .topLeading) {
                                IRCComposerTextView(
                                    text: $draft,
                                    substitutions: state.composerSubstitutions,
                                    maximumUTF8Bytes: composerMaximumBytes,
                                    font: state.chatFont.nsFont(size: textMetrics.size(15)),
                                    workspaceFocus: $workspaceFocus,
                                    focusTarget: .composer(selection),
                                    focusRequestID: composerFocusRequestID,
                                    measuredHeight: $composerTextHeight,
                                    onSubmit: send,
                                    onTab: completeComposer,
                                    onHistory: { direction, currentDraft in
                                        state.navigateComposerHistory(
                                            direction,
                                            from: currentDraft,
                                            for: selection
                                        )
                                    }
                                )
                                if draft.isEmpty {
                                    Text("Message \(title)")
                                        .font(state.chatFont.font(size: textMetrics.size(15)))
                                        .foregroundStyle(.tertiary)
                                        .allowsHitTesting(false)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(height: composerTextHeight)
                            .padding(.vertical, textMetrics.spacing(9))
                            .accessibilityLabel("Message to \(title)")
                            .accessibilityHint("Type one IRC message. Press Return to send or Tab to complete a command or nickname.")
                            if state.showsComposerEmojiButton {
                                remainingBytesLabel
                                    .padding(.bottom, textMetrics.spacing(11))
                                inFieldComposerButtons
                            }
                        }
                        .padding(.leading, textMetrics.spacing(12))
                        .padding(.trailing, textMetrics.spacing(state.showsComposerEmojiButton ? 5 : 12))
                        .ircFieldBackground(in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        if !state.showsComposerEmojiButton {
                            remainingBytesLabel
                            Button(action: send) {
                                Image(systemName: "arrow.up")
                                    .font(.system(size: textMetrics.size(14), weight: .bold))
                                    .frame(width: textMetrics.spacing(30), height: textMetrics.spacing(30))
                            }
                            .buttonStyle(.borderedProminent).clipShape(Circle())
                            .disabled(!canSendDraft)
                            .accessibilityLabel("Send message")
                            .accessibilityHint("Sends the message to \(title)")
                        }
                    }
                    .padding(.horizontal, textMetrics.spacing(20))
                    .padding(.vertical, textMetrics.spacing(14))
                    .ircBarBackground()
                }
            }
        }
        // The inspector must own the whole conversation column, header
        // included. On macOS 26 the system split view adds a 52pt titlebar
        // background (toolbar scroll pocket) at its own top edge, so attaching
        // the inspector below the header rendered that pocket as a thick band
        // under the header whenever the window toolbar uses the default
        // (automatic) background.
        .inspector(isPresented: memberListPresentation) {
            if isChannel {
                ChannelMemberList(
                    state: state,
                    selection: selection,
                    headerHeight: state.showsTopicBar ? topicBarHeight : nil
                )
                    .id(selection)
                    .inspectorColumnWidth(
                        min: textMetrics.spacing(210),
                        ideal: textMetrics.spacing(238),
                        max: textMetrics.spacing(310)
                    )
            }
        }
        // A channel/DM switch changes whether the inspector is available,
        // not the user's inspector preference. Treat that navigation as an
        // immediate layout change while preserving the native animation for
        // toolbar- and menu-driven inspector toggles.
        .transaction(value: isChannel) { transaction in
            transaction.disablesAnimations = true
        }
        .onAppear {
#if DEBUG
            TranscriptDebugLog.navigation("conversation-appeared", selection: selection)
#endif
            state.markRead(selection)
            state.resetComposerHistoryNavigation(for: selection)
            draft = state.boundedComposerDraft(state.draft(for: selection), for: selection)
            if state.workspaceFocusRequest?.target != .composer(selection) {
                state.requestComposerFocus()
            }
        }
        .onChange(of: selection) { oldSelection, newSelection in
            state.markRead(newSelection)
            state.resetComposerHistoryNavigation(for: oldSelection)
            state.resetComposerHistoryNavigation(for: newSelection)
            draft = state.boundedComposerDraft(
                state.draft(for: newSelection),
                for: newSelection
            )
            tabCompletion = nil
            commandCompletion = nil
            pendingURL = nil
            showsTopic = false
            if state.workspaceFocusRequest?.target != .composer(newSelection) {
                state.requestComposerFocus()
            }
        }
        .onChange(of: draft) { _, newDraft in
            let boundedDraft = state.boundedComposerDraft(newDraft, for: selection)
            if boundedDraft != newDraft {
                draft = boundedDraft
                return
            }
            state.setDraft(boundedDraft, for: selection)
            if tabCompletion?.completedDraft != boundedDraft {
                tabCompletion = nil
            }
            if commandCompletion?.completedDraft != boundedDraft {
                commandCompletion = nil
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            openURL(url)
            return .handled
        })
        .sheet(item: $pendingURL) { pendingURL in
            LinkWarningView(
                url: pendingURL.url,
                onCancel: { self.pendingURL = nil },
                onOpen: { dontShowAgain in
                    if dontShowAgain {
                        state.warnBeforeOpeningLinks = false
                    }
                    self.pendingURL = nil
                    openInBrowser(pendingURL.url)
                }
            )
        }
    }

    private func openURL(_ url: URL) {
        if let channel = IRCInternalLink.channelName(from: url) {
            state.joinChannel(named: channel, from: selection)
            return
        }
        guard Self.isWebURL(url) else { return }
        if state.warnBeforeOpeningLinks {
            pendingURL = PendingURL(url: url)
        } else {
            openInBrowser(url)
        }
    }

    private func openInBrowser(_ url: URL) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = !state.opensLinksInBackground
        NSWorkspace.shared.open(url, configuration: configuration)
    }

    private var composerMaximumBytes: Int? {
        draft.first == "/" ? nil : state.maximumMessageBytes(for: selection)
    }

    private var canSendDraft: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @ViewBuilder
    private var remainingBytesLabel: some View {
        if let remainingMessageBytes, remainingMessageBytes <= 64 {
            Text("\(remainingMessageBytes)")
                .font(.system(size: textMetrics.size(11), weight: .medium, design: .monospaced))
                .foregroundStyle(remainingMessageBytes == 0 ? .orange : .secondary)
                .accessibilityLabel("\(remainingMessageBytes) message bytes remaining")
                .help("\(remainingMessageBytes) UTF-8 bytes remaining")
        }
    }

    /// Emoji and send buttons drawn inside the message field. Both are the
    /// same circle, sized to sit within a single-line field with even
    /// margins, and stay pinned to the last line as the field grows.
    private var inFieldComposerButtons: some View {
        let diameter = textMetrics.spacing(26)
        return HStack(spacing: textMetrics.spacing(4)) {
            Button(action: showEmojiPicker) {
                // The glyph is itself a disc, so size it to read as the
                // same circle as the send button beside it.
                Image(systemName: "face.smiling")
                    .font(.system(size: textMetrics.size(23)))
                    .foregroundStyle(.secondary)
                    .frame(width: diameter, height: diameter)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Emoji & Symbols")
            .accessibilityLabel("Insert emoji")
            .accessibilityHint("Opens the emoji picker for the message to \(title)")
            Button(action: send) {
                Image(systemName: "arrow.up")
                    .font(.system(size: textMetrics.size(13), weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: diameter, height: diameter)
                    .background(.tint, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(!canSendDraft)
            .opacity(canSendDraft ? 1 : 0.45)
            .help("Send")
            .accessibilityLabel("Send message")
            .accessibilityHint("Sends the message to \(title)")
        }
        .padding(.bottom, textMetrics.spacing(5))
    }

    /// The system picker inserts into the first responder, so the composer
    /// has to hold focus before the picker opens. Going through the window
    /// directly avoids racing the asynchronous workspace focus request.
    private func showEmojiPicker() {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow,
              let composer = IRCComposerNativeTextView.composer(in: window) else { return }
        if window.firstResponder !== composer {
            window.makeFirstResponder(composer)
        }
        composer.showEmojiPickerAtTrailingEdge()
    }

    private var composerFocusRequestID: UUID? {
        guard let request = state.workspaceFocusRequest,
              request.target == .composer(selection) else { return nil }
        return request.id
    }

    private var remainingMessageBytes: Int? {
        composerMaximumBytes.map { max(0, $0 - draft.utf8.count) }
    }

    private static func isWebURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if state.send(text, to: selection) {
            draft = ""
        }
    }

    private func completeComposer() -> Bool {
        completeCommand() || completeRecipient()
    }

    private func completeCommand() -> Bool {
        guard draft.first == "/" else { return false }
        let commandStart = draft.index(after: draft.startIndex)
        guard commandStart <= draft.endIndex,
              !draft[commandStart...].contains(where: { $0.isWhitespace }) else { return false }

        let commandRange = commandStart..<draft.endIndex
        if var completion = commandCompletion,
           completion.completedDraft == draft,
           !completion.candidates.isEmpty {
            completion.index = (completion.index + 1) % completion.candidates.count
            draft.replaceSubrange(commandRange, with: completion.candidates[completion.index].lowercased())
            completion.completedDraft = draft
            commandCompletion = completion
            return true
        }

        let prefix = draft[commandRange].uppercased()
        let candidates = Self.supportedCommands.filter { $0.hasPrefix(prefix) }
        guard let firstCandidate = candidates.first else { return false }
        draft.replaceSubrange(commandRange, with: firstCandidate.lowercased())
        commandCompletion = CommandTabCompletion(
            candidates: candidates,
            index: 0,
            completedDraft: draft
        )
        return true
    }

    private static let supportedCommands = [
        "AWAY", "BAN", "CLEAR", "CTCP", "DEOP", "DEVOICE", "DISCONNECT", "HOP", "IGNORE", "INVITE", "JOIN", "KICK", "KILL", "LIST", "ME",
        "MODE", "MOTD", "MSG", "MUTE", "NAMES", "NICK", "NOTICE", "PART",
        "OP", "PING", "QUERY", "QUIT", "SERVER", "SHOWIGNORES", "SHOWMUTES", "SLAP", "TOPIC",
        "UNIGNORE", "UNMUTE", "VERSION",
        "VOICE", "WHO", "WHOIS"
    ]

    private func completeRecipient() -> Bool {
        guard isChannel,
              let completion = IRCComposerCompletion.recipientCompletion(
                in: draft,
                nicknames: state.members(for: selection).map(\.nickname),
                suffix: state.nicknameCompletionSuffix,
                continuing: tabCompletion
              ) else { return false }
        draft = completion.completedDraft
        tabCompletion = completion
        return true
    }

}

enum IRCComposerCompletion {
    static func recipientCompletion(
        in input: String,
        nicknames: [String],
        suffix: String,
        continuing previous: RecipientTabCompletion? = nil
    ) -> RecipientTabCompletion? {
        // Continue before parsing: an appended space no longer belongs to the
        // nickname token, but repeated Tab presses must replace that same nick.
        if var completion = previous, completion.completedDraft == input {
            completion.index = (completion.index + 1) % completion.candidates.count
            return completion
        }

        guard let context = recipientContext(in: input) else { return nil }
        let candidates = nicknames
            .filter { $0.lowercased().hasPrefix(context.prefix.lowercased()) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        guard !candidates.isEmpty else { return nil }

        let trimmedSuffix = suffix.trimmingCharacters(in: .whitespacesAndNewlines)
        let addressesRecipient = context.command == nil && context.range.lowerBound == input.startIndex
        let appendedSuffix = addressesRecipient && !trimmedSuffix.isEmpty ? trimmedSuffix + " " : ""
        return RecipientTabCompletion(
            candidates: candidates,
            textBeforeRecipient: String(input[..<context.range.lowerBound]),
            textAfterRecipient: appendedSuffix + String(input[context.range.upperBound...])
        )
    }

    static func recipientContext(in input: String) -> RecipientCompletionContext? {
        guard input.first == "/" else {
            guard !input.isEmpty else { return nil }
            let tokenStart = input.lastIndex(where: \.isWhitespace)
                .map { input.index(after: $0) }
                ?? input.startIndex
            return RecipientCompletionContext(
                command: nil,
                prefix: String(input[tokenStart...]),
                range: tokenStart..<input.endIndex
            )
        }

        let commandStart = input.index(after: input.startIndex)
        guard commandStart < input.endIndex else { return nil }
        let commandEnd = input[commandStart...].firstIndex(where: { $0.isWhitespace }) ?? input.endIndex
        let command = String(input[commandStart..<commandEnd]).uppercased()
        guard commandEnd < input.endIndex else { return nil }

        var tokens: [(text: String, range: Range<String.Index>)] = []
        var index = commandEnd
        while index < input.endIndex {
            while index < input.endIndex, input[index].isWhitespace {
                index = input.index(after: index)
            }
            guard index < input.endIndex else { break }
            let start = index
            while index < input.endIndex, !input[index].isWhitespace {
                index = input.index(after: index)
            }
            tokens.append((String(input[start..<index]), start..<index))
        }

        guard let recipientIndex = recipientArgumentIndex(for: command, tokens: tokens) else { return nil }
        guard tokens.count == recipientIndex || tokens.count == recipientIndex + 1 else { return nil }
        if tokens.count == recipientIndex + 1 {
            let token = tokens[recipientIndex]
            return RecipientCompletionContext(command: command, prefix: token.text, range: token.range)
        }
        guard input.last?.isWhitespace == true else { return nil }
        return RecipientCompletionContext(command: command, prefix: "", range: input.endIndex..<input.endIndex)
    }

    private static func recipientArgumentIndex(
        for command: String,
        tokens: [(text: String, range: Range<String.Index>)]
    ) -> Int? {
        switch command {
        case "SLAP", "PING", "MSG", "QUERY", "NOTICE", "WHOIS", "CTCP", "VERSION", "IGNORE", "UNIGNORE", "INVITE", "KILL", "WHO", "MODE":
            return 0
        case "OP", "DEOP", "VOICE", "DEVOICE":
            let conventionalChannelTypes = Set("#&+!")
            return tokens.first?.text.first.map(conventionalChannelTypes.contains) == true ? 1 : 0
        case "KICK":
            return 1
        default:
            return nil
        }
    }
}

private struct IRCComposerTextView: NSViewRepresentable {
    @Binding var text: String
    let substitutions: IRCComposerSubstitutionPreferences
    let maximumUTF8Bytes: Int?
    let font: NSFont
    let workspaceFocus: FocusState<IRCWorkspaceFocus?>.Binding
    let focusTarget: IRCWorkspaceFocus
    let focusRequestID: UUID?
    @Binding var measuredHeight: CGFloat
    let onSubmit: () -> Void
    let onTab: () -> Bool
    let onHistory: (IRCComposerHistoryDirection, String) -> String?

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.autohidesScrollers = true

        let textView = IRCComposerNativeTextView()
        textView.delegate = context.coordinator
        textView.identifier = IRCComposerNativeTextView.composerIdentifier
        textView.string = text
        textView.font = font
        textView.textColor = .labelColor
        textView.drawsBackground = false
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(
            width: scrollView.contentSize.width,
            height: .greatestFiniteMagnitude
        )
        textView.onSubmit = onSubmit
        textView.onTab = onTab
        textView.onHistory = onHistory
        textView.configureSubstitutions(using: substitutions)
        textView.onDidMoveToWindow = { [weak textView, weak coordinator = context.coordinator] in
            guard let textView, let coordinator else { return }
            coordinator.scheduleFocusIfNeeded(for: textView)
        }
        scrollView.documentView = textView

        DispatchQueue.main.async {
            context.coordinator.updateLayout(for: textView, in: scrollView)
            context.coordinator.scheduleFocusIfNeeded(for: textView)
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? IRCComposerNativeTextView else { return }
        let didChangeConversation = context.coordinator.parent.focusTarget != focusTarget
        context.coordinator.parent = self
        textView.font = font
        textView.onSubmit = onSubmit
        textView.onTab = onTab
        textView.onHistory = onHistory

        let didReplaceText = textView.string != text
        if didReplaceText {
            context.coordinator.isUpdatingProgrammatically = true
            textView.string = text
            textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
            context.coordinator.isUpdatingProgrammatically = false
        }
        if didChangeConversation || didReplaceText {
            textView.undoManager?.removeAllActions()
        }
        context.coordinator.updateLayout(for: textView, in: scrollView)
        context.coordinator.scheduleFocusIfNeeded(for: textView)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: IRCComposerTextView
        var isUpdatingProgrammatically = false
        private var handledFocusRequestID: UUID?
        private var hasPendingFocusAttempt = false

        init(parent: IRCComposerTextView) {
            self.parent = parent
        }

        func textDidBeginEditing(_ notification: Notification) {
            if parent.workspaceFocus.wrappedValue != parent.focusTarget {
                parent.workspaceFocus.wrappedValue = parent.focusTarget
            }
        }

        func textDidEndEditing(_ notification: Notification) {
            if parent.workspaceFocus.wrappedValue == parent.focusTarget {
                parent.workspaceFocus.wrappedValue = nil
            }
        }

        func scheduleFocusIfNeeded(for textView: IRCComposerNativeTextView) {
            if textView.window?.firstResponder === textView {
                handledFocusRequestID = parent.focusRequestID
                return
            }
            let hasUnprocessedRequest = parent.focusRequestID.map {
                $0 != handledFocusRequestID
            } ?? false
            guard hasUnprocessedRequest || parent.workspaceFocus.wrappedValue == parent.focusTarget,
                  !hasPendingFocusAttempt else { return }

            hasPendingFocusAttempt = true
            DispatchQueue.main.async { [weak self, weak textView] in
                guard let self, let textView else { return }
                self.hasPendingFocusAttempt = false

                let hasUnprocessedRequest = self.parent.focusRequestID.map {
                    $0 != self.handledFocusRequestID
                } ?? false
                guard hasUnprocessedRequest
                        || self.parent.workspaceFocus.wrappedValue == self.parent.focusTarget,
                      let window = textView.window else { return }
                if window.firstResponder === textView {
                    self.handledFocusRequestID = self.parent.focusRequestID
                    return
                }

                if window.makeFirstResponder(textView),
                   let focusRequestID = self.parent.focusRequestID {
                    self.handledFocusRequestID = focusRequestID
                }
            }
        }

        func textDidChange(_ notification: Notification) {
            guard !isUpdatingProgrammatically,
                  let textView = notification.object as? IRCComposerNativeTextView,
                  let scrollView = textView.enclosingScrollView else { return }
            parent.text = textView.string
            updateLayout(for: textView, in: scrollView)
        }

        func textView(
            _ textView: NSTextView,
            shouldChangeTextIn affectedCharRange: NSRange,
            replacementString: String?
        ) -> Bool {
            guard let maximumUTF8Bytes = parent.maximumUTF8Bytes,
                  let replacementString else { return true }

            let currentText = textView.string as NSString
            guard NSMaxRange(affectedCharRange) <= currentText.length else { return false }
            let retainedText = currentText.replacingCharacters(
                in: affectedCharRange,
                with: ""
            )
            let availableBytes = maximumUTF8Bytes - retainedText.utf8.count
            let boundedReplacement = IRCTextFraming.prefix(
                replacementString,
                fittingUTF8ByteCount: availableBytes
            )
            guard boundedReplacement != replacementString else { return true }

            isUpdatingProgrammatically = true
            textView.textStorage?.replaceCharacters(
                in: affectedCharRange,
                with: boundedReplacement
            )
            let insertionLocation = affectedCharRange.location
                + (boundedReplacement as NSString).length
            textView.setSelectedRange(NSRange(location: insertionLocation, length: 0))
            parent.text = textView.string
            isUpdatingProgrammatically = false
            if let scrollView = textView.enclosingScrollView {
                updateLayout(for: textView, in: scrollView)
            }
            return false
        }

        func updateLayout(for textView: NSTextView, in scrollView: NSScrollView) {
            let contentWidth = scrollView.contentSize.width
            guard contentWidth > 0,
                  let textContainer = textView.textContainer,
                  let layoutManager = textView.layoutManager else { return }
            textContainer.containerSize = NSSize(
                width: contentWidth,
                height: .greatestFiniteMagnitude
            )
            layoutManager.ensureLayout(for: textContainer)

            let lineHeight = ceil(
                (textView.font ?? parent.font).ascender
                    - (textView.font ?? parent.font).descender
                    + (textView.font ?? parent.font).leading
            )
            let usedHeight = ceil(layoutManager.usedRect(for: textContainer).height)
            let desiredHeight = min(max(lineHeight, usedHeight), lineHeight * 5)
            let documentHeight = max(desiredHeight, usedHeight)
            if textView.frame.width != contentWidth || textView.frame.height != documentHeight {
                textView.frame = NSRect(
                    x: 0,
                    y: 0,
                    width: contentWidth,
                    height: documentHeight
                )
            }
            if abs(parent.measuredHeight - desiredHeight) > 0.5 {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.parent.measuredHeight = desiredHeight
                }
            }
            textView.scrollRangeToVisible(textView.selectedRange())
        }
    }
}

private struct ChannelTopicPopover: View {
    let topic: String
    let channelTypes: Set<Character>
    let rendersIRCFormatting: Bool

    private var renderedTopic: AttributedString {
        IRCMessageTextRenderer.linkifiedText(
            for: IRCMessage(sender: "", text: topic, channelTypes: channelTypes),
            rendersIRCFormatting: rendersIRCFormatting
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Channel Topic", systemImage: "text.quote")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text(renderedTopic)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Copy Topic", systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(
                        IRCMessageTextRenderer.plainText(topic),
                        forType: .string
                    )
                }
            }
        }
        .padding(18)
        .frame(width: 440, alignment: .leading)
    }
}

private struct ConversationTranscript: View {
    let state: IRCAppState
    let selection: SidebarItem
    let chatFont: IRCChatFont
    let usesColoredNicknames: Bool
    let usesMonospacedServerMessages: Bool
    let rendersIRCFormatting: Bool
    let automaticallyPreviewsLinks: Bool
    let automaticallyPreviewsImages: Bool
    let messageSpacing: IRCMessageSpacing
    let channelEventVisibility: IRCChannelEventVisibility
    @ObservedObject var previewExpansion: IRCMessagePreviewExpansionStore
    @ObservedObject private var updates: IRCRevisionSignal
#if DEBUG
    @State private var debugInstanceID = UUID()
    @State private var debugLastRevisionLog = Date.distantPast
#endif
    @Environment(\.ircTextMetrics) private var textMetrics
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.ircThemePalette) private var themePalette
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        state: IRCAppState,
        selection: SidebarItem,
        chatFont: IRCChatFont,
        usesColoredNicknames: Bool,
        usesMonospacedServerMessages: Bool,
        rendersIRCFormatting: Bool,
        automaticallyPreviewsLinks: Bool,
        automaticallyPreviewsImages: Bool,
        messageSpacing: IRCMessageSpacing,
        channelEventVisibility: IRCChannelEventVisibility,
        previewExpansion: IRCMessagePreviewExpansionStore
    ) {
        self.state = state
        self.selection = selection
        self.chatFont = chatFont
        self.usesColoredNicknames = usesColoredNicknames
        self.usesMonospacedServerMessages = usesMonospacedServerMessages
        self.rendersIRCFormatting = rendersIRCFormatting
        self.automaticallyPreviewsLinks = automaticallyPreviewsLinks
        self.automaticallyPreviewsImages = automaticallyPreviewsImages
        self.messageSpacing = messageSpacing
        self.channelEventVisibility = channelEventVisibility
        self.previewExpansion = previewExpansion
        _updates = ObservedObject(wrappedValue: state.messageUpdates(for: selection))
    }

    var body: some View {
        let revision = updates.revision
        let allMessages = state.messages(
            for: selection,
            channelEventVisibility: channelEventVisibility
        )
        let previewLayoutInvalidation: IRCTranscriptRowLayoutInvalidation? =
            previewExpansion.latestLayoutChange(for: selection).map { change in
                IRCTranscriptRowLayoutInvalidation(
                    messageIDs: change.messageIDs,
                    revision: change.revision,
                    skipsReloadWhenRowsAlreadySettled: change.isPreviewLoadFallback
                )
            }
#if DEBUG
        let debugContext = TranscriptDebugContext(
            instanceID: debugInstanceID,
            selection: selection,
            title: state.title(for: selection),
            revision: revision,
            messageCount: allMessages.count,
            lastMessageID: allMessages.last?.id
        )
        let initialPositionHandler: ((IRCTranscriptTableGeometry) -> Void)? = { _ in
            TranscriptDebugLog.state("initial-positioned", context: debugContext)
        }
        let followingTailHandler: ((Bool, IRCTranscriptTableGeometry) -> Void)? = { newValue, _ in
            TranscriptDebugLog.state(
                "following-tail-changed-\(newValue)",
                context: debugContext
            )
        }
        let tailPositionHandler: ((Bool, IRCTranscriptTableGeometry) -> Void)? = { animated, _ in
            TranscriptDebugLog.state(
                animated ? "tail-positioned-animated" : "tail-positioned",
                context: debugContext
            )
        }
        let debugGeometryHandler: ((String, IRCTranscriptTableGeometry) -> Void)? = { event, geometry in
            TranscriptDebugLog.geometry(event, context: debugContext, geometry: geometry)
        }
#else
        let initialPositionHandler: ((IRCTranscriptTableGeometry) -> Void)? = nil
        let followingTailHandler: ((Bool, IRCTranscriptTableGeometry) -> Void)? = nil
        let tailPositionHandler: ((Bool, IRCTranscriptTableGeometry) -> Void)? = nil
        let debugGeometryHandler: ((String, IRCTranscriptTableGeometry) -> Void)? = nil
#endif

        IRCTranscriptTable(
            contentIdentity: selection,
            messages: allMessages,
            updateRevision: revision,
            estimatedRowHeight: textMetrics.size(24),
            rowSpacing: messageSpacing == .compact ? 0 : textMetrics.spacing(3),
            allowsTailAnimation: !reduceMotion,
            renderConfiguration: [
                chatFont.rawValue,
                String(usesColoredNicknames),
                String(usesMonospacedServerMessages),
                String(rendersIRCFormatting),
                String(automaticallyPreviewsLinks),
                String(automaticallyPreviewsImages),
                messageSpacing.rawValue,
                String(describing: textMetrics.bodySize),
                String(describing: colorScheme),
                state.applicationAppearance.rawValue
            ].joined(separator: "|"),
            rowLayoutInvalidation: previewLayoutInvalidation,
            makeRow: { message in
                AnyView(
                    messageRow(for: message)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, textMetrics.spacing(24))
                        .environment(\.ircTextMetrics, textMetrics)
                        .environment(\.colorScheme, colorScheme)
                        .environment(\.ircThemePalette, themePalette)
                        .environment(\.openURL, openURL)
                )
            },
            onInitialPositioned: initialPositionHandler,
            onFollowingTailChange: followingTailHandler,
            onTailPositioned: tailPositionHandler,
            onGeometryChange: debugGeometryHandler
        )
        .accessibilityAddTraits(.updatesFrequently)
        .ircCustomWindowBackground()
        .accessibilityLabel("Conversation messages")
        .onChange(of: allMessages.first?.id) { _, _ in
            previewExpansion.retainMessages(
                withIDs: Set(allMessages.lazy.map(\.id)),
                in: selection
            )
        }
#if DEBUG
        .onAppear {
            TranscriptDebugLog.state("appeared", context: debugContext)
        }
        .onDisappear {
            TranscriptDebugLog.state("disappeared", context: debugContext)
        }
        .onChange(of: revision) { _, _ in
            let now = Date()
            guard now.timeIntervalSince(debugLastRevisionLog) >= 0.5 else { return }
            debugLastRevisionLog = now
            TranscriptDebugLog.state("revision-changed", context: debugContext)
        }
#endif
    }

    private func messageRow(for message: IRCMessage) -> some View {
        MessageRow(
            message: message,
            state: state,
            selection: selection,
            chatFont: chatFont,
            usesColoredNicknames: usesColoredNicknames,
            usesMonospacedServerMessages: usesMonospacedServerMessages,
            rendersIRCFormatting: rendersIRCFormatting,
            automaticallyPreviewsLinks: automaticallyPreviewsLinks,
            automaticallyPreviewsImages: automaticallyPreviewsImages,
            messageSpacing: messageSpacing,
            previewExpansion: previewExpansion
        )
        .id(message.id)
    }
}

#if DEBUG
private struct TranscriptDebugContext {
    let instanceID: UUID
    let selectionDescription: String
    let title: String
    let revision: Int
    let messageCount: Int
    let lastMessageDescription: String

    init(
        instanceID: UUID,
        selection: SidebarItem,
        title: String,
        revision: Int,
        messageCount: Int,
        lastMessageID: UUID?
    ) {
        self.instanceID = instanceID
        selectionDescription = String(describing: selection)
        self.title = title
        self.revision = revision
        self.messageCount = messageCount
        lastMessageDescription = lastMessageID?.uuidString ?? "nil"
    }
}

private enum TranscriptDebugLog {
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "Netsplit",
        category: "Transcript"
    )

    static func navigation(_ event: String, selection: SidebarItem?) {
        let uptime = ProcessInfo.processInfo.systemUptime
        logger.debug(
            "navigation event=\(event, privacy: .public) uptime=\(uptime, privacy: .public) selection=\(String(describing: selection), privacy: .public)"
        )
    }

    static func state(
        _ event: String,
        context: TranscriptDebugContext
    ) {
        let uptime = ProcessInfo.processInfo.systemUptime
        logger.debug(
            "state event=\(event, privacy: .public) uptime=\(uptime, privacy: .public) view=\(context.instanceID.uuidString, privacy: .public) selection=\(context.selectionDescription, privacy: .public) title=\(context.title, privacy: .public) revision=\(context.revision, privacy: .public) messages=\(context.messageCount, privacy: .public) last=\(context.lastMessageDescription, privacy: .public)"
        )
    }

    static func geometry(
        _ event: String,
        context: TranscriptDebugContext,
        geometry: IRCTranscriptTableGeometry
    ) {
        let visibleDescription = NSStringFromRect(geometry.visibleBounds)
        let contentDescription = NSStringFromRect(geometry.contentBounds)
        let frameDescription = NSStringFromRect(geometry.documentFrame)
        let distanceFromBottom = geometry.contentIsFlipped
            ? geometry.contentBounds.maxY - geometry.visibleBounds.maxY
            : geometry.visibleBounds.minY - geometry.contentBounds.minY
        let uptime = ProcessInfo.processInfo.systemUptime
        logger.debug(
            "geometry event=\(event, privacy: .public) uptime=\(uptime, privacy: .public) view=\(context.instanceID.uuidString, privacy: .public) selection=\(context.selectionDescription, privacy: .public) title=\(context.title, privacy: .public) revision=\(context.revision, privacy: .public) messages=\(context.messageCount, privacy: .public) visible=\(visibleDescription, privacy: .public) content=\(contentDescription, privacy: .public) frame=\(frameDescription, privacy: .public) flipped=\(geometry.contentIsFlipped, privacy: .public) bottomDistance=\(distanceFromBottom, privacy: .public)"
        )
    }
}
#endif

struct RecipientCompletionContext {
    let command: String?
    let prefix: String
    let range: Range<String.Index>
}

struct RecipientTabCompletion {
    fileprivate let candidates: [String]
    fileprivate let textBeforeRecipient: String
    fileprivate let textAfterRecipient: String
    fileprivate var index = 0

    var completedDraft: String {
        textBeforeRecipient + candidates[index] + textAfterRecipient
    }
}

private struct CommandTabCompletion {
    let candidates: [String]
    var index: Int
    var completedDraft: String
}

private struct ChannelMemberList: View {
    @ObservedObject var state: IRCAppState
    let selection: SidebarItem
    /// Height of the conversation's topic bar, when it is showing. The header
    /// here takes the same height so its divider continues the topic bar's.
    let headerHeight: CGFloat?
    @ObservedObject private var updates: IRCRevisionSignal
    @State private var search = ""
    @Environment(\.ircTextMetrics) private var textMetrics

    init(state: IRCAppState, selection: SidebarItem, headerHeight: CGFloat?) {
        self.state = state
        self.selection = selection
        self.headerHeight = headerHeight
        _updates = ObservedObject(wrappedValue: state.memberUpdates(for: selection))
    }

    private func filteredMembers(from members: [ChannelMember]) -> [ChannelMember] {
        guard !search.isEmpty else { return members }
        return members.filter { $0.nickname.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        let _ = updates.revision
        let members = state.members(for: selection)
        let ignoreSnapshot = state.ignoreSnapshot(for: selection)

        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: textMetrics.spacing(headerHeight == nil ? 10 : 6)) {
                HStack {
                    Text("Members")
                        .font(.system(size: textMetrics.size(16), weight: .semibold))
                    Spacer()
                    Text("\(members.count)")
                        .font(.system(size: textMetrics.size(11), design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, textMetrics.spacing(16))

                TextField("Filter members", text: $search)
                    .font(.system(size: textMetrics.size(13)))
                    .textFieldStyle(.roundedBorder)
                    .padding(.horizontal, textMetrics.spacing(12))
            }
            .padding(.top, headerHeight == nil ? textMetrics.spacing(15) : 0)
            .padding(.bottom, headerHeight == nil ? textMetrics.spacing(10) : 0)
            .frame(height: headerHeight)

            Divider()
                .ircDivider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(filteredMembers(from: members)) { member in
                        ChannelMemberRow(
                            member: member,
                            isIgnored: ignoreSnapshot?.contains(member.nickname) ?? false,
                            state: state,
                            selection: selection
                        )
                    }
                }
                .padding(.vertical, textMetrics.spacing(5))
            }
        }
        .frame(
            minWidth: textMetrics.spacing(210),
            idealWidth: textMetrics.spacing(238),
            maxWidth: textMetrics.spacing(310)
        )
        .ircBarBackground()
    }
}

private struct ChannelMemberRow: View {
    let member: ChannelMember
    let isIgnored: Bool
    let state: IRCAppState
    let selection: SidebarItem
    @State private var isHovered = false
    @Environment(\.ircTextMetrics) private var textMetrics
    @Environment(\.ircThemePalette) private var themePalette

    var body: some View {
        HStack(spacing: textMetrics.spacing(8)) {
            Group {
                if isIgnored {
                    Image(systemName: "person.slash.fill")
                        .font(.system(size: textMetrics.size(10)))
                } else {
                    Text(member.prefix.map(String.init) ?? "")
                        .font(.system(size: textMetrics.size(12), weight: .bold, design: .monospaced))
                }
            }
            .foregroundStyle(
                member.role == nil || isIgnored
                    ? Color.secondary
                    : themePalette?.accent ?? Color.accentColor
            )
            .frame(width: textMetrics.spacing(14), alignment: .center)

            Text(member.nickname)
                .font(.system(size: textMetrics.size(14)))
                .foregroundStyle(isIgnored ? .secondary : .primary)
                .lineLimit(1)

            Spacer(minLength: 4)

            if let role = member.role {
                Text(role)
                    .font(.system(size: textMetrics.size(10), weight: .medium))
                    .padding(.horizontal, textMetrics.spacing(6))
                    .padding(.vertical, textMetrics.spacing(2))
                    .ircBadgeStyle()
            }
        }
        .padding(.horizontal, textMetrics.spacing(12))
        .padding(.vertical, textMetrics.spacing(6))
        .background(isHovered ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .padding(.horizontal, textMetrics.spacing(5))
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(count: 2) {
            startDirectMessage()
        }
        .focusable()
        .onKeyPress(.return) {
            startDirectMessage()
            return .handled
        }
        .onKeyPress(.space) {
            startDirectMessage()
            return .handled
        }
        .contextMenu {
            NicknameContextMenu(
                nickname: member.nickname,
                isIgnored: isIgnored,
                state: state,
                selection: selection
            )
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(member.role.map { "\(member.nickname), \($0)" } ?? member.nickname)
        .accessibilityValue(isIgnored ? "Ignored" : "Not ignored")
        .accessibilityHint("Starts a private message")
        .accessibilityAction {
            startDirectMessage()
        }
        .accessibilityAction(named: "View Whois") {
            state.requestWhois(for: member.nickname, from: selection)
        }
        .accessibilityAction(named: isIgnored ? "Unignore" : "Ignore") {
            if isIgnored {
                state.unignore(member.nickname, from: selection)
            } else {
                state.ignore(member.nickname, from: selection)
            }
        }
    }

    private func startDirectMessage() {
        state.startDirectMessage(with: member.nickname, from: selection)
    }
}

private struct NicknameContextMenu: View {
    let nickname: String
    let isIgnored: Bool
    @ObservedObject var state: IRCAppState
    let selection: SidebarItem
    @ObservedObject private var memberUpdates: IRCRevisionSignal

    init(
        nickname: String,
        isIgnored: Bool,
        state: IRCAppState,
        selection: SidebarItem
    ) {
        self.nickname = nickname
        self.isIgnored = isIgnored
        self.state = state
        self.selection = selection
        _memberUpdates = ObservedObject(wrappedValue: state.memberUpdates(for: selection))
    }

    var body: some View {
        let _ = memberUpdates.revision
        let moderationState = state.moderationState(for: nickname, in: selection)

        Button("Message \(nickname)", systemImage: "message") {
            state.startDirectMessage(with: nickname, from: selection)
        }
        Button("Whois \(nickname)", systemImage: "person.text.rectangle") {
            state.requestWhois(for: nickname, from: selection)
        }
        if state.showsCTCPCommandsInUserMenu {
            Divider()
            ForEach(IRCCTCPCommand.allCases) { command in
                Button("CTCP \(command.label) \(nickname)", systemImage: ctcpSystemImage(for: command)) {
                    state.requestCTCP(command, of: nickname, from: selection)
                }
            }
        }
        Divider()
        if isIgnored {
            Button("Unignore \(nickname)", systemImage: "person") {
                state.unignore(nickname, from: selection)
            }
        } else {
            Button("Ignore \(nickname)", systemImage: "person.slash") {
                state.ignore(nickname, from: selection)
            }
        }
        if state.canModerate(nickname, in: selection) {
            Divider()
            if moderationState?.supportsVoice == true {
                if moderationState?.hasVoice == true {
                    Button("Remove Voice from \(nickname)", systemImage: "speaker.slash") {
                        state.setVoice(false, for: nickname, in: selection)
                    }
                } else {
                    Button("Give Voice to \(nickname)", systemImage: "speaker.wave.2") {
                        state.setVoice(true, for: nickname, in: selection)
                    }
                }
            }
            if moderationState?.supportsOperator == true {
                if moderationState?.hasOperator == true {
                    Button("Remove Operator from \(nickname)", systemImage: "person.badge.minus") {
                        state.setOperator(false, for: nickname, in: selection)
                    }
                } else {
                    Button("Give Operator to \(nickname)", systemImage: "person.badge.plus") {
                        state.setOperator(true, for: nickname, in: selection)
                    }
                }
            }
            Divider()
            Button("Kick \(nickname)", systemImage: "rectangle.portrait.and.arrow.right") {
                state.kick(nickname, from: selection)
            }
            Button("Ban \(nickname)", systemImage: "nosign") {
                state.ban(nickname, from: selection)
            }
            Button("Ban and Kick \(nickname)", systemImage: "person.crop.circle.badge.xmark") {
                state.banAndKick(nickname, from: selection)
            }
        }
    }

    private func ctcpSystemImage(for command: IRCCTCPCommand) -> String {
        switch command {
        case .version: "info.circle"
        case .ping: "wave.3.right"
        case .time: "clock"
        case .clientInfo: "list.bullet.rectangle"
        }
    }
}

private struct ChannelBanListView: View {
    @ObservedObject var state: IRCAppState
    let channel: Conversation
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ircTextMetrics) private var textMetrics

    private var selection: SidebarItem { .channel(channel.id) }
    private var bans: [IRCBanEntry] { state.bans(for: selection) }
    private var isLoading: Bool { state.isRequestingBans(for: selection) }
    private var canRemoveBans: Bool { state.canManageChannel(in: selection) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: textMetrics.spacing(4)) {
                    Text("Channel Bans")
                        .font(.system(size: textMetrics.size(22), weight: .semibold))
                    Text(channel.name)
                        .font(.system(size: textMetrics.size(14)))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Loading channel bans")
                }
            }
            .padding(textMetrics.spacing(20))

            Divider()

            Group {
                if let error = state.banListError(for: selection), !isLoading {
                    ContentUnavailableView {
                        Label("Couldn’t Load Bans", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("Try Again") {
                            state.requestBanList(for: selection)
                        }
                    }
                } else if bans.isEmpty, !isLoading {
                    ContentUnavailableView(
                        "No Bans",
                        systemImage: "shield.checkered",
                        description: Text("The server reported no ban masks for \(channel.name).")
                    )
                } else {
                    List(bans) { ban in
                        HStack(spacing: textMetrics.spacing(12)) {
                            VStack(alignment: .leading, spacing: textMetrics.spacing(4)) {
                                Text(ban.mask)
                                    .font(.system(
                                        size: textMetrics.size(14),
                                        design: .monospaced
                                    ))
                                    .textSelection(.enabled)
                                if ban.setBy != nil || ban.setAt != nil {
                                    Text(banDetails(ban))
                                        .font(.system(size: textMetrics.size(12)))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: textMetrics.spacing(16))
                            Button("Unban", systemImage: "trash") {
                                state.removeBan(ban, from: selection)
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .disabled(!canRemoveBans)
                            .help(canRemoveBans
                                ? "Remove \(ban.mask)"
                                : "Operator privileges are required to remove bans")
                        }
                        .padding(.vertical, textMetrics.spacing(4))
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            HStack {
                if !canRemoveBans {
                    Label("Operator privileges are required to unban.", systemImage: "lock")
                        .font(.system(size: textMetrics.size(12)))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Refresh") {
                    state.requestBanList(for: selection)
                }
                .disabled(isLoading)
                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(textMetrics.spacing(16))
        }
        .frame(minWidth: textMetrics.spacing(560), minHeight: textMetrics.spacing(390))
        .task(id: channel.id) {
            state.requestBanList(for: selection)
        }
    }

    private func banDetails(_ ban: IRCBanEntry) -> String {
        let setter = ban.setBy.map { "Set by \($0)" }
        let date = ban.setAt.map {
            $0.formatted(date: .abbreviated, time: .shortened)
        }
        return [setter, date].compactMap { $0 }.joined(separator: " · ")
    }
}

private struct MessageRow: View {
    let message: IRCMessage
    let state: IRCAppState
    let selection: SidebarItem
    let chatFont: IRCChatFont
    let usesColoredNicknames: Bool
    let usesMonospacedServerMessages: Bool
    let rendersIRCFormatting: Bool
    let automaticallyPreviewsLinks: Bool
    let automaticallyPreviewsImages: Bool
    let messageSpacing: IRCMessageSpacing
    let previewExpansion: IRCMessagePreviewExpansionStore
    @State private var isSenderHovered = false
    @State private var showsFullSender = false
    @Environment(\.ircTextMetrics) private var textMetrics
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.ircThemePalette) private var themePalette

    private var timestampFontSize: CGFloat { textMetrics.size(11) }
    private var timestampColumnWidth: CGFloat { textMetrics.spacing(64) }
    private var senderColumnWidth: CGFloat { textMetrics.spacing(116) }

    var body: some View {
        let previews = IRCMessagePreviewPolicy.previews(
            for: message,
            in: selection,
            showsLinkPreviews: automaticallyPreviewsLinks,
            showsImagePreviews: automaticallyPreviewsImages
        )

        HStack(alignment: .firstTextBaseline, spacing: textMetrics.spacing(8)) {
            Text(message.timestamp, format: .dateTime.hour().minute())
                .font(.system(size: timestampFontSize, design: .monospaced)).foregroundStyle(.tertiary)
                .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                .frame(width: timestampColumnWidth, alignment: .trailing)

            if message.isSystem {
                VStack(alignment: .leading, spacing: textMetrics.spacing(8)) {
                    HStack(alignment: .firstTextBaseline, spacing: textMetrics.spacing(10)) {
                        Image(systemName: "circle.fill")
                            .font(.system(size: textMetrics.size(5)))
                            .foregroundStyle(.tertiary)
                            .frame(width: textMetrics.spacing(10))
                            .accessibilityHidden(true)
                        Text(linkifiedText)
                            .font(serverMessageFont)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    MessagePreviewStack(
                        previews: previews,
                        messageID: message.id,
                        selection: selection,
                        expansion: previewExpansion
                    )
                        .padding(.leading, textMetrics.spacing(20))
                }
            } else {
                VStack(alignment: .leading, spacing: textMetrics.spacing(8)) {
                    HStack(alignment: .firstTextBaseline, spacing: textMetrics.spacing(10)) {
                        interactiveSenderText
                            .onHover { isHovered in
                                isSenderHovered = isHovered
                                if !isHovered { showsFullSender = false }
                            }
                            .task(id: isSenderHovered) {
                                guard isSenderHovered, isSenderTruncated else { return }
                                try? await Task.sleep(for: .milliseconds(400))
                                guard !Task.isCancelled, isSenderHovered else { return }
                                showsFullSender = true
                            }
                            .popover(isPresented: $showsFullSender, arrowEdge: .bottom) {
                                Text(message.sender)
                                    .font(chatFont.font(size: textMetrics.size(13), weight: .medium))
                                    .textSelection(.enabled)
                                    .padding(.horizontal, textMetrics.spacing(11))
                                    .padding(.vertical, textMetrics.spacing(7))
                            }
                        Text(linkifiedText)
                            .font(chatFont.font(size: textMetrics.bodySize))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    MessagePreviewStack(
                        previews: previews,
                        messageID: message.id,
                        selection: selection,
                        expansion: previewExpansion
                    )
                        .padding(.leading, senderColumnWidth + textMetrics.spacing(10))
                }
            }
        }
        .padding(.vertical, verticalPadding)
        .accessibilityElement(children: previews.isEmpty ? .combine : .contain)
        .accessibilityLabel(accessibilityText)
    }

    private static let attributedTextCache = IRCMessageTextCache(countLimit: 5_500)

    private var serverMessageFont: Font {
        let font: IRCChatFont = usesMonospacedServerMessages && !chatFont.isMonospaced ? .monospaced : chatFont
        return font.font(size: textMetrics.bodySize)
    }

    @ViewBuilder
    private var interactiveSenderText: some View {
        if let nickname = message.interactiveNickname {
            senderText
                .contentShape(Rectangle())
                // Same gesture as the member list.
                .onTapGesture(count: 2) {
                    state.startDirectMessage(with: nickname, from: selection)
                }
                .contextMenu {
                    NicknameContextMenu(
                        nickname: nickname,
                        isIgnored: state.isIgnored(nickname, from: selection),
                        state: state,
                        selection: selection
                    )
                }
        } else {
            senderText
        }
    }

    private var senderText: some View {
        Text(message.sender)
            .font(chatFont.font(size: textMetrics.size(15), weight: .semibold))
            .foregroundStyle(nicknameColor)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(width: senderColumnWidth, alignment: .leading)
    }

    private var isSenderTruncated: Bool {
        IRCNicknameTruncationPolicy.isTruncated(
            message.sender,
            availableWidth: senderColumnWidth,
            font: chatFont.nsFont(size: textMetrics.size(15), weight: .semibold)
        )
    }

    private var linkifiedText: AttributedString {
        Self.attributedTextCache.attributedText(
            for: message,
            rendersIRCFormatting: rendersIRCFormatting
        )
    }

    private var accessibilityText: String {
        let time = message.timestamp.formatted(date: .omitted, time: .shortened)
        let sender = IRCMessageTextRenderer.plainText(message.sender)
        let text = IRCMessageTextRenderer.plainText(message.text)
        return "\(time), \(sender): \(text)"
    }

    private var verticalPadding: CGFloat {
        guard messageSpacing == .comfortable else { return 0 }
        return textMetrics.spacing(message.isSystem ? 1 : 2)
    }

    private var nicknameColor: Color {
        guard usesColoredNicknames else { return .accentColor }
        let palette = themePalette?.nicknameColors
            ?? (colorScheme == .dark ? Self.darkNicknamePalette : Self.lightNicknamePalette)
        var hash: UInt64 = 1_469_598_103_934_665_603
        for scalar in message.resolvedNicknameColorKey.lowercased().unicodeScalars {
            hash ^= UInt64(scalar.value)
            hash &*= 1_099_511_628_211
        }
        return palette[Int(hash % UInt64(palette.count))]
    }

    // Tailwind's 700/800 shades remain readable on light backgrounds, while
    // the corresponding 300 shades preserve contrast in dark appearance.
    private static let lightNicknamePalette: [Color] = [
        Color(red: 0.114, green: 0.306, blue: 0.847),
        Color(red: 0.494, green: 0.133, blue: 0.808),
        Color(red: 0.604, green: 0.204, blue: 0.071),
        Color(red: 0.745, green: 0.094, blue: 0.365),
        Color(red: 0.086, green: 0.396, blue: 0.204),
        Color(red: 0.263, green: 0.220, blue: 0.792),
        Color(red: 0.067, green: 0.369, blue: 0.349),
        Color(red: 0.725, green: 0.110, blue: 0.110)
    ]

    private static let darkNicknamePalette: [Color] = [
        Color(red: 0.576, green: 0.773, blue: 0.992),
        Color(red: 0.847, green: 0.706, blue: 0.996),
        Color(red: 0.992, green: 0.729, blue: 0.455),
        Color(red: 0.976, green: 0.659, blue: 0.831),
        Color(red: 0.525, green: 0.937, blue: 0.675),
        Color(red: 0.647, green: 0.706, blue: 0.988),
        Color(red: 0.369, green: 0.918, blue: 0.831),
        Color(red: 0.988, green: 0.647, blue: 0.647)
    ]

}

enum IRCNicknameTruncationPolicy {
    static func isTruncated(
        _ nickname: String,
        availableWidth: CGFloat,
        fontSize: CGFloat
    ) -> Bool {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        return isTruncated(nickname, availableWidth: availableWidth, font: font)
    }

    static func isTruncated(
        _ nickname: String,
        availableWidth: CGFloat,
        font: NSFont
    ) -> Bool {
        guard availableWidth > 0, !nickname.isEmpty else { return false }
        let renderedWidth = (nickname as NSString).size(withAttributes: [.font: font]).width
        return renderedWidth.rounded(.up) > availableWidth.rounded(.down)
    }
}

private struct PendingURL: Identifiable {
    let id = UUID()
    let url: URL
}

private struct LinkWarningView: View {
    let url: URL
    let onCancel: () -> Void
    let onOpen: (Bool) -> Void
    @State private var dontShowAgain = false
    @Environment(\.ircThemePalette) private var themePalette

    private var destination: String {
        url.host(percentEncoded: true) ?? url.absoluteString
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.yellow)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 7) {
                    Text("Open External Link?")
                        .font(.title2.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text("Links in IRC messages can lead to deceptive or malicious content. Only continue if you trust the sender and destination.")
                        .ircWarningSecondaryText()
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                Text(destination)
                    .font(.headline)
                Text(url.absoluteString)
                    .font(.callout.monospaced())
                    .modifier(LinkWarningURLTextModifier())
                    .textSelection(.enabled)
                    .lineLimit(3)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .ircEmphasizedCallout(in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            Toggle("Don’t show this warning again", isOn: $dontShowAgain)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                if let themePalette {
                    Button { onOpen(dontShowAgain) } label: {
                        Text("Open Link")
                            .foregroundStyle(themePalette.prominentButtonText)
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button("Open Link") { onOpen(dontShowAgain) }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(22)
        .frame(width: 490)
    }
}

private struct LinkWarningURLTextModifier: ViewModifier {
    @Environment(\.ircThemePalette) private var palette

    @ViewBuilder
    func body(content: Content) -> some View {
        if let palette {
            content.foregroundStyle(palette.emphasizedText)
        } else {
            content.foregroundStyle(.secondary)
        }
    }
}

#Preview {
    ContentView(state: IRCAppState()).frame(width: 1150, height: 720)
}

private extension ToolbarContent {
    @ToolbarContentBuilder
    func ircHidingSharedToolbarBackground() -> some ToolbarContent {
        if #available(macOS 26.0, *) {
            sharedBackgroundVisibility(.hidden)
        } else {
            self
        }
    }
}
