//
//  Sheets.swift
//  Netsplit
//

import AppKit
import SwiftUI

private struct EditableOnConnectCommand: Identifiable {
    let id = UUID()
    var text: String
}

struct ServerProfileEditor: View {
    @ObservedObject var state: IRCAppState
    let profileToEdit: ServerProfile?
    @Environment(\.dismiss) private var dismiss
    @State private var credentialSnapshot: IRCProfileCredentialSnapshot
    @State private var draftProfileID: UUID
    @State private var credentialSaveFailed = false
    @State private var hasLoadedCredentials: Bool
    @State private var name: String
    @State private var hostname: String
    @State private var port: String
    @State private var useTLS: Bool
    @State private var allowInvalidCertificates: Bool
    @State private var autoConnect: Bool
    @State private var nicknameOverride: String
    @State private var realNameOverride: String
    @State private var mentionNotificationsOverride: Bool?
    @State private var serverPassword: String
    @State private var useSASL: Bool
    @State private var saslUsername: String
    @State private var saslPassword: String
    @State private var beforeFavoritesJoinedCommands: [EditableOnConnectCommand]
    @State private var afterFavoritesJoinedCommands: [EditableOnConnectCommand]
    @State private var useSSHTunnel: Bool
    @State private var sshHostname: String
    @State private var sshPort: String
    @State private var sshUsername: String
    @State private var sshPassword: String
    @State private var sshPrivateKey: String
    @State private var sshKeyFilename: String?
    @State private var sshKeyError: String?
    @State private var resetSSHHostKey = false
    @State private var confirmsDeletion = false

    init(state: IRCAppState, profileToEdit: ServerProfile? = nil) {
        self.state = state
        self.profileToEdit = profileToEdit
        // SwiftUI can reconstruct this value repeatedly while the sheet is open.
        // Read Keychain once when the editor appears, outside view construction.
        let credentials = IRCProfileCredentialSnapshot()
        _hasLoadedCredentials = State(initialValue: profileToEdit == nil)
        _credentialSnapshot = State(initialValue: credentials)
        _draftProfileID = State(initialValue: profileToEdit?.id ?? UUID())
        _name = State(initialValue: profileToEdit?.name ?? "")
        _hostname = State(initialValue: profileToEdit?.hostname ?? "")
        _port = State(initialValue: String(profileToEdit?.port ?? 6697))
        _useTLS = State(initialValue: profileToEdit?.useTLS ?? true)
        _allowInvalidCertificates = State(initialValue: profileToEdit?.allowInvalidCertificates ?? false)
        _autoConnect = State(initialValue: profileToEdit?.autoConnect ?? false)
        _nicknameOverride = State(
            initialValue: IRCIdentityValidation.nicknameLimitedToMaximumLength(
                profileToEdit?.nicknameOverride ?? ""
            )
        )
        _realNameOverride = State(initialValue: profileToEdit?.realNameOverride ?? "")
        _mentionNotificationsOverride = State(initialValue: profileToEdit?.mentionNotificationsOverride)
        _serverPassword = State(initialValue: credentials.serverPassword ?? "")
        _useSASL = State(initialValue: profileToEdit?.useSASL ?? false)
        _saslUsername = State(initialValue: profileToEdit?.saslUsername ?? "")
        _saslPassword = State(initialValue: credentials.saslPassword ?? "")
        let onConnectCommands = credentials.onConnectCommands
            ?? IRCOnConnectCommandPhases()
        _beforeFavoritesJoinedCommands = State(
            initialValue: onConnectCommands.beforeFavoritesJoined.map {
                EditableOnConnectCommand(text: $0)
            }
        )
        _afterFavoritesJoinedCommands = State(
            initialValue: onConnectCommands.afterFavoritesJoined.map {
                EditableOnConnectCommand(text: $0)
            }
        )
        _useSSHTunnel = State(initialValue: profileToEdit?.useSSHTunnel ?? false)
        _sshHostname = State(initialValue: profileToEdit?.sshHostname ?? "")
        _sshPort = State(initialValue: String(profileToEdit?.sshPort ?? 22))
        _sshUsername = State(initialValue: profileToEdit?.sshUsername ?? "")
        _sshPassword = State(initialValue: credentials.sshPassword ?? "")
        _sshPrivateKey = State(initialValue: credentials.sshPrivateKey ?? "")
        _sshKeyFilename = State(initialValue: profileToEdit?.sshKeyFilename)
    }

    private var isEditing: Bool { profileToEdit != nil }
    private var hasSSHAuthentication: Bool {
        !sshPassword.isEmpty || !sshPrivateKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || credentialSnapshot.sshPassword == nil || credentialSnapshot.sshPrivateKey == nil
    }
    private var nicknameOverrideError: String? {
        let nickname = nicknameOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        return nickname.isEmpty ? nil : IRCIdentityValidation.nicknameError(nickname)
    }
    private var ircPort: UInt16? {
        guard let value = UInt16(port), value > 0 else { return nil }
        return value
    }
    private var parsedSSHPort: UInt16? {
        guard let value = UInt16(sshPort), value > 0 else { return nil }
        return value
    }
    private var canSave: Bool {
        guard hasLoadedCredentials else { return false }
        guard !hostname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        guard ircPort != nil, nicknameOverrideError == nil else { return false }
        guard !useSASL || !saslPassword.isEmpty || credentialSnapshot.saslPassword == nil else { return false }
        guard useSSHTunnel else { return true }
        return !sshHostname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !sshUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && parsedSSHPort != nil
            && hasSSHAuthentication
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(isEditing ? "Edit Server Profile" : "Add a Server")
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(isEditing ? "Profile changes apply the next time you connect." : "Create a connection profile for any IRC network.")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.vertical, 22)

            Divider()
                .ircDivider()

            ScrollView {
                VStack(spacing: 18) {
                    if credentialSaveFailed {
                        ServerEditorHelpText("Some credentials could not be saved. Your changes are still here; try saving again.", tint: .red, isError: true)
                    }
                    if credentialSnapshot.hasUnavailableValues {
                        ServerEditorHelpText("Some saved credentials could not be read. Leave those fields unchanged to keep their saved values, or enter replacements.")
                    }
                    connectionSection
                    identitySection
                    notificationsSection
                    authenticationSection
                    onConnectSection
                    sshSection
                }
                .padding(24)
            }
            .accessibilityLabel("Server profile settings")

            Divider()
                .ircDivider()

            HStack {
                if profileToEdit != nil {
                    Button("Delete Profile…", role: .destructive) {
                        confirmsDeletion = true
                    }
                }
                if let profileToEdit, profileToEdit.isBuiltIn, profileToEdit.isPresetModified == true {
                    Button("Restore Default") {
                        state.restorePreset(profileToEdit)
                        dismiss()
                    }
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isEditing ? "Save Changes" : "Add Server", action: saveProfile)
                .buttonStyle(.borderedProminent)
                .disabled(!canSave)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .frame(width: 680, height: 720)
        .alert("Could Not Import SSH Key", isPresented: Binding(
            get: { sshKeyError != nil },
            set: { if !$0 { sshKeyError = nil } }
        )) {
            Button("OK", role: .cancel) { sshKeyError = nil }
        } message: {
            Text(sshKeyError ?? "")
        }
        .confirmationDialog(
            "Delete \(profileToEdit?.name ?? "this server profile")?",
            isPresented: $confirmsDeletion
        ) {
            Button("Delete Profile", role: .destructive) {
                guard let profileToEdit else { return }
                state.delete(profileToEdit)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "This removes the profile and its saved credentials. "
                    + "If it is connected, Netsplit will disconnect it first."
            )
        }
        .onAppear(perform: loadCredentialsIfNeeded)
    }

    private func loadCredentialsIfNeeded() {
        guard !hasLoadedCredentials, let profileToEdit else { return }
        hasLoadedCredentials = true
        let credentials = state.credentialSnapshot(for: profileToEdit)
        credentialSnapshot = credentials
        serverPassword = credentials.serverPassword ?? ""
        saslPassword = credentials.saslPassword ?? ""
        sshPassword = credentials.sshPassword ?? ""
        sshPrivateKey = credentials.sshPrivateKey ?? ""
        let commands = credentials.onConnectCommands ?? IRCOnConnectCommandPhases()
        beforeFavoritesJoinedCommands = commands.beforeFavoritesJoined.map { EditableOnConnectCommand(text: $0) }
        afterFavoritesJoinedCommands = commands.afterFavoritesJoined.map { EditableOnConnectCommand(text: $0) }
    }

    private var connectionSection: some View {
        ServerEditorSection(title: "Connection", systemImage: "network") {
            ServerEditorFieldRow("Name") {
                TextField("My IRC Network", text: $name, prompt: Text("My IRC Network"))
                    .accessibilityLabel("Profile name")
                    .accessibilityHint("A name used to identify this IRC network")
            }
            ServerEditorFieldRow("Server address") {
                TextField("irc.example.org", text: $hostname, prompt: Text("irc.example.org"))
                    .accessibilityLabel("Server address")
            }
            ServerEditorFieldRow("Port") {
                TextField("6697", text: $port)
                    .accessibilityLabel("IRC port")
            }
            if ircPort == nil {
                ServerEditorHelpText("Enter an IRC port between 1 and 65535.", tint: .red, isError: true)
            }
            ServerEditorToggleRow("Use encrypted connection (TLS)", isOn: $useTLS)
            if useTLS {
                ServerEditorToggleRow("Accept invalid or self-signed certificates", isOn: $allowInvalidCertificates)
                if allowInvalidCertificates {
                    ServerEditorHelpText("The connection is still encrypted, but Netsplit will not verify this server's identity. Only use this for a server you run or trust, such as a bouncer with a self-signed certificate.", tint: .orange)
                }
            }
            ServerEditorToggleRow("Connect automatically at launch", isOn: $autoConnect)
        }
    }

    private var identitySection: some View {
        ServerEditorSection(title: "Identity", systemImage: "person.crop.circle") {
            ServerEditorFieldRow("Nickname") {
                TextField("Use global nickname", text: $nicknameOverride, prompt: Text("Use global nickname"))
                    .onChange(of: nicknameOverride) { _, newValue in
                        nicknameOverride = IRCIdentityValidation.nicknameLimitedToMaximumLength(newValue)
                    }
                    .accessibilityLabel("Nickname override")
                    .accessibilityHint("Leave blank to use the global nickname. Limited to \(IRCIdentityValidation.maximumNicknameLength) characters.")
            }
            if let nicknameOverrideError {
                ServerEditorHelpText(nicknameOverrideError, tint: .red, isError: true)
            }
            ServerEditorFieldRow("Real name") {
                TextField("Use global real name", text: $realNameOverride, prompt: Text("Use global real name"))
                    .accessibilityLabel("Real name override")
                    .accessibilityHint("Leave blank to use the global real name")
            }
            ServerEditorHelpText("Leave either field blank to use its global value from Settings. Set a value here when this network requires a different identity. Nicknames are limited to \(IRCIdentityValidation.maximumNicknameLength) characters.")
        }
    }

    private var authenticationSection: some View {
        ServerEditorSection(title: "Server Authentication", systemImage: "key") {
            ServerEditorFieldRow("Server password") {
                SecureField("Optional", text: $serverPassword)
                    .accessibilityLabel("Server password")
            }
            ServerEditorToggleRow("Authenticate with SASL", isOn: $useSASL)
            if useSASL {
                ServerEditorFieldRow("SASL username") {
                    TextField("Use server nickname", text: $saslUsername, prompt: Text("Use server nickname"))
                        .accessibilityLabel("SASL username")
                }
                ServerEditorFieldRow("SASL password") {
                    SecureField("Required for SASL", text: $saslPassword)
                        .accessibilityLabel("SASL password")
                }
                if saslPassword.isEmpty && credentialSnapshot.saslPassword != nil {
                    ServerEditorHelpText("Enter a SASL password or turn off SASL authentication.", tint: .red, isError: true)
                }
            }
            ServerEditorHelpText("Passwords are stored in your macOS Keychain. SASL PLAIN is requested only when the IRC server advertises SASL support.")
        }
    }

    private var notificationsSection: some View {
        ServerEditorSection(title: "Notifications", systemImage: "bell") {
            ServerEditorFieldRow("Username mentions") {
                Picker("Username mentions", selection: $mentionNotificationsOverride) {
                    Text("Use Global Setting").tag(nil as Bool?)
                    Text("On").tag(true as Bool?)
                    Text("Off").tag(false as Bool?)
                }
                .labelsHidden()
                .accessibilityLabel("Username mention notifications")
            }
            ServerEditorHelpText("Choose whether this server follows the global setting in Netsplit Settings or overrides it.")
        }
    }

    private var sshSection: some View {
        ServerEditorSection(title: "SSH Tunnel", systemImage: "point.3.connected.trianglepath.dotted") {
            ServerEditorToggleRow("Connect through an SSH tunnel", isOn: $useSSHTunnel)
            if useSSHTunnel {
                ServerEditorFieldRow("SSH hostname") {
                    TextField("ssh.example.org", text: $sshHostname, prompt: Text("ssh.example.org"))
                        .accessibilityLabel("SSH hostname")
                }
                ServerEditorFieldRow("SSH port") {
                    TextField("22", text: $sshPort)
                        .accessibilityLabel("SSH port")
                }
                if parsedSSHPort == nil {
                    ServerEditorHelpText("Enter an SSH port between 1 and 65535.", tint: .red, isError: true)
                }
                ServerEditorFieldRow("SSH username") {
                    TextField("Username", text: $sshUsername)
                        .accessibilityLabel("SSH username")
                }
                ServerEditorFieldRow("SSH password") {
                    SecureField("Optional when using a key", text: $sshPassword)
                        .accessibilityLabel("SSH password")
                }
                ServerEditorFieldRow("Private key") {
                    HStack(spacing: 10) {
                        Button(sshKeyFilename == nil ? "Choose Key…" : "Replace Key…") {
                            chooseSSHKey()
                        }
                        .accessibilityLabel(sshKeyFilename == nil ? "Choose SSH private key" : "Replace SSH private key")
                        if let sshKeyFilename {
                            Text(sshKeyFilename)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .foregroundStyle(.secondary)
                                .accessibilityLabel("Selected private key: \(sshKeyFilename)")
                            Spacer(minLength: 4)
                            Button("Remove") {
                                self.sshKeyFilename = nil
                                sshPrivateKey = ""
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove SSH private key")
                        }
                    }
                }
                if !hasSSHAuthentication {
                    ServerEditorHelpText("Add an SSH password or private key to connect.", tint: .red, isError: true)
                }
                ServerEditorHelpText("SSH credentials are stored in Keychain. Unencrypted OpenSSH Ed25519 keys are recommended; many modern servers reject the legacy signature used by this transport for RSA keys.")
                ServerEditorHelpText("The SSH host identity is learned on first connection and pinned to this server profile.")
                if profileToEdit?.sshTrustedHostKey != nil {
                    ServerEditorFieldRow("Host identity") {
                        Button(resetSSHHostKey ? "Will Be Forgotten When Saved" : "Forget Saved Identity") {
                            resetSSHHostKey = true
                        }
                        .disabled(resetSSHHostKey)
                    }
                }
            } else {
                ServerEditorHelpText("IRC connects directly to the server when this option is off.")
            }
        }
    }

    private var onConnectSection: some View {
        ServerEditorSection(title: "On Connect", systemImage: "terminal") {
            OnConnectCommandEditor(
                title: "Before Favorites Are Joined",
                helpText: "Use this phase for authentication or account setup that must finish before channels are joined.",
                placeholder: "/msg NickServ IDENTIFY password",
                commands: $beforeFavoritesJoinedCommands
            )
            Divider()
                .ircDivider()
            OnConnectCommandEditor(
                title: "After Favorites Are Joined",
                helpText: "Use this phase for channel setup such as requesting operator status or setting topics.",
                placeholder: "/msg ChanServ OP #channel",
                commands: $afterFavoritesJoinedCommands
            )
            ServerEditorHelpText("Commands run in order, 0.5 seconds apart. Netsplit waits 2 seconds after the final pre-join command, joins retained and favorite channels, then runs the post-join commands after those attempts complete. If a server leaves a join unanswered, Netsplit continues after 20 seconds.")
            ServerEditorHelpText("Client commands such as /msg, /nickserv and /identify are accepted, as are raw IRC commands. Commands are stored securely in your macOS Keychain and are not written to the server log.")
        }
    }

    private func saveProfile() {
        let cleanHost = hostname.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let ircPort else { return }
        let savedSSHPort: UInt16
        if useSSHTunnel {
            guard let parsedSSHPort else { return }
            savedSSHPort = parsedSSHPort
        } else {
            savedSSHPort = parsedSSHPort ?? 22
        }
        let onConnectCommands = IRCOnConnectCommandPhases(
            beforeFavoritesJoined: beforeFavoritesJoinedCommands.map(\.text),
            afterFavoritesJoined: afterFavoritesJoinedCommands.map(\.text)
        )
        let changes = credentialSnapshot.changes(
            serverPassword: serverPassword,
            saslPassword: saslPassword,
            onConnectCommands: onConnectCommands,
            sshPassword: sshPassword,
            sshPrivateKey: sshPrivateKey
        )
        let result: IRCProfileSaveResult
        if let profileToEdit {
            result = state.updateProfile(profileToEdit, name: displayName.isEmpty ? cleanHost : displayName, hostname: cleanHost, port: ircPort, useTLS: useTLS, allowInvalidCertificates: useTLS && allowInvalidCertificates, autoConnect: autoConnect, nicknameOverride: nicknameOverride, realNameOverride: realNameOverride, mentionNotificationsOverride: mentionNotificationsOverride, credentials: changes, useSASL: useSASL, saslUsername: saslUsername, useSSHTunnel: useSSHTunnel, sshHostname: sshHostname, sshPort: savedSSHPort, sshUsername: sshUsername, sshKeyFilename: sshKeyFilename, resetSSHHostKey: resetSSHHostKey)
        } else {
            result = state.addProfile(id: draftProfileID, name: displayName.isEmpty ? cleanHost : displayName, hostname: cleanHost, port: ircPort, useTLS: useTLS, allowInvalidCertificates: useTLS && allowInvalidCertificates, autoConnect: autoConnect, nicknameOverride: nicknameOverride, realNameOverride: realNameOverride, mentionNotificationsOverride: mentionNotificationsOverride, credentials: changes, useSASL: useSASL, saslUsername: saslUsername, useSSHTunnel: useSSHTunnel, sshHostname: sshHostname, sshPort: savedSSHPort, sshUsername: sshUsername, sshKeyFilename: sshKeyFilename)
        }
        credentialSnapshot.recordSavedChanges(result.savedCredentials)
        credentialSaveFailed = !result.succeeded
        if result.succeeded { dismiss() }
    }

    private func chooseSSHKey() {
        let panel = NSOpenPanel()
        panel.title = "Choose an SSH Private Key"
        panel.message = "Select the private key, such as id_ed25519 or id_rsa — not the matching .pub file."
        panel.prompt = "Choose Private Key"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        // Give this picker its own state instead of inheriting the last folder
        // used by an unrelated NSOpenPanel elsewhere in the app.
        panel.identifier = NSUserInterfaceItemIdentifier("Netsplit.SSHPrivateKeyPicker")

        let defaultSSHDirectory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".ssh", isDirectory: true)
        if FileManager.default.fileExists(atPath: defaultSSHDirectory.path) {
            panel.directoryURL = defaultSSHDirectory
            let preferredKeyNames = ["id_ed25519", "id_rsa"]
            if let preferredKeyName = preferredKeyNames.first(where: {
                FileManager.default.fileExists(
                    atPath: defaultSSHDirectory.appendingPathComponent($0).path
                )
            }) {
                panel.nameFieldStringValue = preferredKeyName
            }
        }

        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            importSSHPrivateKey(from: url)
        }
    }

    private func importSSHPrivateKey(from url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        do {
            let data = try Data(contentsOf: url)
            guard data.count <= 256 * 1024, let key = String(data: data, encoding: .utf8) else {
                sshKeyError = "The selected file could not be read as a text SSH private key."
                return
            }
            let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            if url.pathExtension.lowercased() == "pub"
                || trimmedKey.hasPrefix("ssh-rsa ")
                || trimmedKey.hasPrefix("ssh-ed25519 ")
                || trimmedKey.hasPrefix("ecdsa-sha2-") {
                sshKeyError = "That is an SSH public key. Select the matching private key instead — usually the file with the same name but without the .pub extension."
                return
            }
            guard trimmedKey.hasPrefix("-----BEGIN OPENSSH PRIVATE KEY-----") else {
                sshKeyError = "Netsplit currently supports unencrypted OpenSSH private keys. Select id_ed25519 (recommended) or id_rsa, not a .pub file."
                return
            }
            sshPrivateKey = key
            sshKeyFilename = url.lastPathComponent
        } catch {
            sshKeyError = "The selected file could not be read as an SSH private key."
        }
    }
}

private struct OnConnectCommandEditor: View {
    let title: String
    let helpText: String
    let placeholder: String
    @Binding var commands: [EditableOnConnectCommand]

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .accessibilityAddTraits(.isHeader)

        if commands.isEmpty {
            ServerEditorHelpText("No commands configured for this phase.")
        } else {
            ForEach(Array(commands.enumerated()), id: \.element.id) { index, command in
                ServerEditorFieldRow("Command \(index + 1)") {
                    HStack(spacing: 8) {
                        TextField(
                            placeholder,
                            text: Binding(
                                get: { commandText(for: command.id) },
                                set: { setCommandText($0, for: command.id) }
                            ),
                            prompt: Text(placeholder)
                        )
                        .accessibilityLabel("\(title) command \(index + 1)")

                        Button {
                            moveCommand(command.id, by: -1)
                        } label: {
                            Image(systemName: "chevron.up")
                        }
                        .buttonStyle(.borderless)
                        .disabled(index == 0)
                        .help("Move command earlier")
                        .accessibilityLabel("Move command \(index + 1) earlier")

                        Button {
                            moveCommand(command.id, by: 1)
                        } label: {
                            Image(systemName: "chevron.down")
                        }
                        .buttonStyle(.borderless)
                        .disabled(index == commands.count - 1)
                        .help("Move command later")
                        .accessibilityLabel("Move command \(index + 1) later")

                        Button(role: .destructive) {
                            commands.removeAll { $0.id == command.id }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help("Remove command")
                        .accessibilityLabel("Remove command \(index + 1)")
                    }
                }
            }
        }

        ServerEditorFieldRow("") {
            Button {
                commands.append(EditableOnConnectCommand(text: ""))
            } label: {
                Label("Add Command", systemImage: "plus")
            }
        }
        ServerEditorHelpText(helpText)
    }

    private func commandText(for id: UUID) -> String {
        commands.first(where: { $0.id == id })?.text ?? ""
    }

    private func setCommandText(_ text: String, for id: UUID) {
        guard let index = commands.firstIndex(where: { $0.id == id }) else { return }
        commands[index].text = text
    }

    private func moveCommand(_ id: UUID, by offset: Int) {
        guard let source = commands.firstIndex(where: { $0.id == id }) else { return }
        let destination = source + offset
        guard commands.indices.contains(destination) else { return }
        commands.swapAt(source, destination)
    }
}

private struct ServerEditorSection<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder let content: Content

    init(title: String, systemImage: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.content = content()
    }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                content
            }
            .padding(.vertical, 4)
        } label: {
            Label(title, systemImage: systemImage)
                .font(.headline)
        }
    }
}

private struct ServerEditorFieldRow<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(label)
                .frame(width: 140, alignment: .trailing)
                .accessibilityHidden(true)
            content
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct ServerEditorToggleRow: View {
    let title: String
    @Binding var isOn: Bool

    init(_ title: String, isOn: Binding<Bool>) {
        self.title = title
        _isOn = isOn
    }

    var body: some View {
        HStack(spacing: 14) {
            Color.clear.frame(width: 140, height: 1)
            Toggle(title, isOn: $isOn)
                .toggleStyle(.checkbox)
            Spacer()
        }
    }
}

private struct ServerEditorHelpText: View {
    let text: String
    let tint: Color
    let isError: Bool

    init(_ text: String, tint: Color = .secondary, isError: Bool = false) {
        self.text = text
        self.tint = tint
        self.isError = isError
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Color.clear.frame(width: 140, height: 1)
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "info.circle")
                    .padding(.top, 1)
                    .accessibilityHidden(true)
                Text(text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.caption)
            .foregroundStyle(tint)
            .help(text)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(isError ? "Error: \(text)" : text)
            Spacer(minLength: 0)
        }
    }
}

struct JumpPalette: View {
    @ObservedObject var state: IRCAppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ircTextMetrics) private var textMetrics
    @State private var search = ""
    @State private var selectedItem: SidebarItem?
    @FocusState private var isSearchFocused: Bool

    private var results: [IRCJumpDestination] {
        state.jumpDestinations(matching: search)
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: textMetrics.spacing(12)) {
                Text("Jump to Server or Conversation")
                    .font(.system(size: textMetrics.size(20), weight: .semibold))
                    .accessibilityAddTraits(.isHeader)

                HStack(spacing: textMetrics.spacing(9)) {
                    Image(systemName: "magnifyingglass")
                        .ircSecondaryText()
                        .accessibilityHidden(true)
                    TextField("Search open servers and conversations", text: $search)
                        .textFieldStyle(.plain)
                        .focused($isSearchFocused)
                        .onSubmit(openSelection)
                        .onKeyPress(.downArrow) {
                            moveSelection(by: 1)
                            return .handled
                        }
                        .onKeyPress(.upArrow) {
                            moveSelection(by: -1)
                            return .handled
                        }
                    if !search.isEmpty {
                        Button {
                            search = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .ircSecondaryText()
                        }
                        .buttonStyle(.plain)
                        .help("Clear search")
                        .accessibilityLabel("Clear jump search")
                    }
                }
                .padding(.horizontal, textMetrics.spacing(11))
                .padding(.vertical, textMetrics.spacing(9))
                .ircFieldBackground(in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .padding(textMetrics.spacing(18))

            Divider()
                .ircDivider()

            Group {
                if results.isEmpty {
                    ContentUnavailableView(
                        search.isEmpty ? "No Active Servers" : "No Matches",
                        systemImage: search.isEmpty ? "network.slash" : "magnifyingglass",
                        description: Text(search.isEmpty
                            ? "Connect to a server to make it available here."
                            : "Try a server, channel, or nickname.")
                    )
                } else {
                    List(selection: $selectedItem) {
                        ForEach(results) { destination in
                            HStack(spacing: textMetrics.spacing(11)) {
                                Image(systemName: destination.kind.icon)
                                    .foregroundStyle(.tint)
                                    .frame(width: textMetrics.spacing(22))
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(destination.title)
                                        .font(.system(size: textMetrics.size(14), weight: .medium))
                                    Text(destination.kind == .server
                                         ? destination.kind.rawValue
                                         : "\(destination.kind.rawValue) on \(destination.serverName)")
                                        .font(.system(size: textMetrics.size(11)))
                                        .ircSecondaryText()
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, textMetrics.spacing(3))
                            .contentShape(Rectangle())
                            .tag(destination.selection)
                            .onTapGesture(count: 2) {
                                state.jump(to: destination)
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel(destination.title)
                            .accessibilityValue("\(destination.kind.rawValue), \(destination.serverName)")
                            .accessibilityHint("Opens this destination")
                            .accessibilityAction {
                                state.jump(to: destination)
                            }
                        }
                    }
                    // A List can retain an out-of-range scroll position when filtering
                    // removes the rows that were previously visible. Give each result
                    // set its own identity so a narrowed list starts at its first row.
                    .id(results.map(\.selection))
                    .listStyle(.inset)
                }
            }
            .frame(height: textMetrics.spacing(290))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(results.count) jump results")

            Divider()
                .ircDivider()

            HStack {
                Text("↑↓ to choose · Return to open")
                    .font(.system(size: textMetrics.size(11)))
                    .ircSecondaryText()
                    .accessibilityHidden(true)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Open") { openSelection() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(selectedDestination == nil)
            }
            .padding(textMetrics.spacing(14))
        }
        .frame(width: textMetrics.spacing(520))
        .onAppear {
            selectedItem = results.first?.selection
            DispatchQueue.main.async { isSearchFocused = true }
        }
        .onChange(of: results.map(\.selection)) { _, resultSelections in
            if !resultSelections.contains(where: { $0 == selectedItem }) {
                selectedItem = resultSelections.first
            }
        }
    }

    private var selectedDestination: IRCJumpDestination? {
        if let selectedItem,
           let selected = results.first(where: { $0.selection == selectedItem }) {
            return selected
        }
        return results.first
    }

    private func moveSelection(by offset: Int) {
        guard !results.isEmpty else { return }
        let currentIndex = selectedItem.flatMap { selected in
            results.firstIndex { $0.selection == selected }
        } ?? (offset > 0 ? -1 : 0)
        let newIndex = min(max(currentIndex + offset, 0), results.count - 1)
        selectedItem = results[newIndex].selection
    }

    private func openSelection() {
        guard let destination = selectedDestination else { return }
        state.jump(to: destination)
    }
}

struct ChannelBrowser: View {
    private struct ListIdentity: Hashable {
        let search: String
        let isLoading: Bool
    }

    @ObservedObject var state: IRCAppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ircTextMetrics) private var textMetrics
    @State private var search = ""
    @FocusState private var isSearchFocused: Bool

    private var profile: ServerProfile? { state.channelBrowserProfile }
    private var availableChannels: [ChannelListing] { state.channelListings(for: profile?.id) }
    private var isLoading: Bool { state.isChannelListingInProgress(for: profile?.id) }

    private var results: [ChannelListing] {
        search.isEmpty ? availableChannels : availableChannels.filter {
            $0.name.localizedCaseInsensitiveContains(search) || $0.topic.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: textMetrics.spacing(14)) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Browse Channels")
                            .font(.system(size: textMetrics.size(22), weight: .semibold))
                            .accessibilityAddTraits(.isHeader)
                        Text(profile?.name ?? "IRC network")
                            .font(.system(size: textMetrics.size(13)))
                            .ircSecondaryText()
                    }
                    Spacer()
                    Button("Done") { dismiss() }
                        .controlSize(textMetrics.scale > 1.15 ? .large : .regular)
                        .keyboardShortcut(.cancelAction)
                }

                HStack(spacing: textMetrics.spacing(12)) {
                    Image(systemName: "magnifyingglass")
                        .ircSecondaryText()
                        .accessibilityHidden(true)
                    TextField("Search channel names and topics", text: $search)
                        .font(.system(size: textMetrics.size(14)))
                        .textFieldStyle(.plain)
                        .focused($isSearchFocused)
                    if !search.isEmpty {
                        Button {
                            search = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .ircSecondaryText()
                        }
                        .buttonStyle(.plain)
                        .help("Clear search")
                        .accessibilityLabel("Clear channel search")
                    }
                }
                .padding(.horizontal, textMetrics.spacing(11))
                .padding(.vertical, textMetrics.spacing(8))
                .ircFieldBackground(in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                HStack(alignment: .firstTextBaseline) {
                    Text(isLoading
                         ? "Receiving the live channel list…"
                         : (search.isEmpty
                            ? "\(availableChannels.count) live channels"
                            : "\(results.count) of \(availableChannels.count) channels"))
                        .font(.system(size: textMetrics.size(12), weight: .medium))
                        .ircSecondaryText()
                        .accessibilityAddTraits(.updatesFrequently)

                    Spacer()

                    Text("⌘-click Join to keep browsing")
                        .font(.system(size: textMetrics.size(12)))
                        .ircSecondaryText()
                }
            }
            .padding(textMetrics.spacing(20))

            Divider()
                .ircDivider()

            Group {
                if !results.isEmpty {
                    List(results) { channel in
                        let isJoined = state.isJoinedChannel(
                            named: channel.name,
                            on: profile?.id
                        )

                        HStack(alignment: .top, spacing: textMetrics.spacing(14)) {
                            Image(systemName: "number")
                                .font(.system(size: textMetrics.size(14), weight: .bold))
                                .foregroundStyle(.tint)
                                .frame(width: textMetrics.spacing(30), height: textMetrics.spacing(30))
                                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: textMetrics.spacing(5)) {
                                Text(channel.name)
                                    .font(.system(size: textMetrics.size(16), weight: .semibold))
                                Text(channel.topic.isEmpty ? "No topic" : channel.topic)
                                    .font(.system(size: textMetrics.size(12)))
                                    .ircSecondaryText()
                                    .lineLimit(2)
                                    .help(channel.topic)
                            }

                            Spacer()

                            Label("\(channel.userCount)", systemImage: "person.2")
                                .font(.system(size: textMetrics.size(11), design: .monospaced))
                                .padding(.horizontal, textMetrics.spacing(8))
                                .padding(.vertical, textMetrics.spacing(5))
                                .ircBadgeStyle()
                                .accessibilityLabel("\(channel.userCount) users")

                            Button(isJoined ? "Joined" : "Join") { join(channel) }
                                .buttonStyle(.borderedProminent)
                                .controlSize(textMetrics.scale > 1.15 ? .large : .small)
                                .disabled(isJoined)
                                .help(isJoined
                                      ? "You are already in \(channel.name)."
                                      : "Join channel. Command-click to keep browsing.")
                                .accessibilityLabel(isJoined
                                                    ? "Already joined \(channel.name)"
                                                    : "Join \(channel.name)")
                                .accessibilityHint(isJoined
                                                   ? ""
                                                   : "Hold Command while activating to join without closing the channel browser")
                        }
                        .padding(.vertical, textMetrics.spacing(7))
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) {
                            guard !isJoined else { return }
                            join(channel)
                        }
                        .accessibilityElement(children: .contain)
                    }
                    // Keep the List stable while sorted batches arrive, then reset
                    // it once when loading finishes so browsing starts at the top.
                    // Search changes also need a fresh offset for filtered results.
                    .id(ListIdentity(search: search, isLoading: isLoading))
                } else if isLoading {
                    VStack(spacing: 12) {
                        ProgressView()
                            .controlSize(.large)
                            .accessibilityLabel("Fetching channels")
                        Text("Fetching channels").font(.title3.weight(.semibold))
                        Text("Large networks can take a moment to return their list.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if !search.isEmpty {
                    ContentUnavailableView.search(text: search)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView {
                        Label("No Channels Returned", systemImage: "number.circle")
                    } description: {
                        Text("The server did not return any channels for this request.")
                    } actions: {
                        Button("Try Again") {
                            guard let profile else { return }
                            state.requestChannelListing(for: profile, forceRefresh: true)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .padding(.bottom, 36)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: textMetrics.spacing(720), minHeight: textMetrics.spacing(540))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            isSearchFocused = true
        }
    }

    private func join(_ channel: ChannelListing) {
        guard !state.isJoinedChannel(named: channel.name, on: profile?.id) else { return }
        let behavior = IRCChannelBrowserJoinBehavior(
            modifierFlags: NSApp.currentEvent?.modifierFlags ?? []
        )
        state.joinFromChannelBrowser(channel, selectConversation: behavior.selectsConversation)
        if !behavior.keepsBrowserOpen {
            dismiss()
        }
    }
}

enum IRCChannelBrowserJoinBehavior: Equatable {
    case joinAndClose
    case joinAndKeepBrowsing

    init(modifierFlags: NSEvent.ModifierFlags) {
        self = modifierFlags.contains(.command) ? .joinAndKeepBrowsing : .joinAndClose
    }

    var keepsBrowserOpen: Bool { self == .joinAndKeepBrowsing }
    var selectsConversation: Bool { self == .joinAndClose }
}

struct SettingsView: View {
    @ObservedObject var state: IRCAppState
    @Environment(\.ircThemePalette) private var themePalette
    @State private var dccDownloadFolderError: String?

    var body: some View {
        TabView {
            generalSettings
                .tabItem { Label("General", systemImage: "gearshape") }
            appearanceSettings
                .tabItem { Label("Appearance", systemImage: "paintbrush") }
            safetySettings
                .tabItem { Label("Safety", systemImage: "shield") }
        }
        .frame(width: 580, height: 620)
        .alert(
            "Couldn’t Use Download Folder",
            isPresented: Binding(
                get: { dccDownloadFolderError != nil },
                set: { if !$0 { dccDownloadFolderError = nil } }
            )
        ) {
            Button("OK") { dccDownloadFolderError = nil }
        } message: {
            Text(dccDownloadFolderError ?? "The folder could not be saved.")
        }
    }

    private var generalSettings: some View {
        Form {
            Section("Identity") {
                TextField("Nickname", text: $state.nickname)
                    .onChange(of: state.nickname) { _, newValue in
                        state.nickname = IRCIdentityValidation.nicknameLimitedToMaximumLength(newValue)
                    }
                    .onSubmit(state.saveIdentity)
                if let nicknameError = IRCIdentityValidation.nicknameError(state.nickname) {
                    Text(nicknameError)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .accessibilityLabel("Error: \(nicknameError)")
                        .accessibilityAddTraits(.updatesFrequently)
                }
                TextField("Real name", text: $state.realName)
                    .onSubmit(state.saveIdentity)
                Text("Used when you connect to an IRC network. Nicknames are limited to \(IRCIdentityValidation.maximumNicknameLength) characters. Some networks may require registration for preferred nicknames.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Connection") {
                TextField("Quit message", text: $state.quitMessage)
                Text("Sent when you disconnect or quit Netsplit. A reason supplied with /disconnect or /quit overrides this message once.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Reconnect automatically", isOn: $state.reconnectAutomatically)
                Text(
                    "After an unexpected disconnect, Netsplit retries with increasing delays "
                    + "and slight random variation, capped at one minute. If Netsplit starts "
                    + "\(IRCAutomaticReconnectLimiter.maximumAttempts) automatic retries for one "
                    + "server in \(Int(IRCAutomaticReconnectLimiter.observationWindow / 60)) "
                    + "minutes, further attempts pause until the retry window clears; Retry Now "
                    + "remains available."
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Netsplit requests standard IRCv3 capabilities when supported by the server, including server timestamps and message tags.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Typing") {
                TextField("Nickname completion suffix", text: $state.nicknameCompletionSuffix, prompt: Text("None"))
                Text("Added with a space when Tab completes the first nickname in a message. Use : or , or enter your own suffix. Leave empty for no suffix or added space.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Notifications") {
                Toggle("Notify me when my username is mentioned", isOn: $state.mentionNotificationsEnabled)
                Text("Individual server profiles can follow or override mention notifications.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Notify me when I receive a direct message", isOn: $state.directMessageNotificationsEnabled)
                Text("Notifications are off by default. macOS may ask for permission when you turn them on.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Menus") {
                Toggle("Show CTCP commands in menu", isOn: $state.showsCTCPCommandsInUserMenu)
                Text("Adds Version, Ping, Time, and Client Info commands when you right-click a nickname.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(16)
    }

    private var appIconSettings: some View {
        Section("App Icon") {
            HStack(spacing: 16) {
                ForEach(IRCAppIcon.allCases) { appIcon in
                    let isSelected = state.appIcon == appIcon
                    Button {
                        state.appIcon = appIcon
                    } label: {
                        VStack(spacing: 4) {
                            Image(nsImage: appIcon.image)
                                .resizable()
                                .interpolation(.high)
                                .frame(width: 64, height: 64)
                                .padding(4)
                                .background(
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .strokeBorder(
                                            isSelected ? (themePalette?.accent ?? Color.accentColor) : .clear,
                                            lineWidth: 2.5
                                        )
                                )
                            Text(appIcon.label)
                                .font(.caption)
                                .foregroundStyle(isSelected ? .primary : .secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(appIcon.label) icon")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }
            Text("Shown in the Dock while Netsplit is open. Finder always shows the default icon.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var appearanceSettings: some View {
        Form {
            Section("Chat Appearance") {
                Picker("Theme", selection: $state.applicationAppearance) {
                    ForEach(IRCApplicationAppearance.settingsCases) { appearance in
                        Label {
                            Text(appearance.label)
                        } icon: {
                            Image(nsImage: appearance.previewImage)
                                .renderingMode(.original)
                        }
                        .tag(appearance)
                    }
                }
                Picker("Message spacing", selection: $state.messageSpacing) {
                    ForEach(IRCMessageSpacing.allCases) { spacing in
                        Text(spacing.label).tag(spacing)
                    }
                }
                .pickerStyle(.segmented)
                Picker("Chat font", selection: $state.chatFont) {
                    Section("Proportional") {
                        ForEach(IRCChatFont.proportionalCases) { chatFont in
                            Text(chatFont.label)
                                .font(chatFont.font(size: 13))
                                .tag(chatFont)
                        }
                    }
                    Section("Monospaced") {
                        ForEach(IRCChatFont.monospacedCases) { chatFont in
                            Text(chatFont.label)
                                .font(chatFont.font(size: 13))
                                .tag(chatFont)
                        }
                    }
                }
                Text("Monospaced fonts keep nicknames and timestamps aligned. All faces ship with macOS.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Use distinct nickname colors", isOn: $state.usesColoredNicknames)
                Toggle("Use monospace for server messages", isOn: $state.usesMonospacedServerMessages)

                HStack {
                    Text("Chat interface text size")
                    Spacer()
                    Text("\(Int(state.transcriptFontSize)) pt")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Slider(
                    value: Binding(
                        get: { state.transcriptFontSize },
                        set: { state.setTranscriptFontSize($0) }
                    ),
                    in: 12...24,
                    step: 1
                )
                .accessibilityLabel("Chat interface text size")
                .accessibilityValue("\(Int(state.transcriptFontSize)) points")
                .accessibilityHint("Adjusts text throughout the chat interface from 12 to 24 points")
                Button("Reset Text Size") { state.resetTranscriptFontSize() }
                Text("Applies to conversations, navigation, member lists, connection cards, and the channel browser. Settings and configuration forms retain the standard macOS text size.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Message Formatting") {
                Toggle("Render IRC colors and text styles", isOn: $state.rendersIRCFormatting)
                Text("Off by default. Netsplit always removes raw IRC control codes; turn this on to display sender-provided colors, bold, italics, underlining, and other supported styles.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Channel Layout") {
                Toggle("Show member list by default", isOn: $state.showsMemberList)
                Text("This also remembers changes made with the toolbar button or Command-B.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Show topic bar", isOn: $state.showsTopicBar)
                Text("Shows the conversation name, network, and channel topic above messages. This also remembers changes made with Command-Shift-T.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Message Field") {
                Toggle("Show emoji button", isOn: $state.showsComposerEmojiButton)
                Text("Off by default. Puts an emoji picker button and the send button inside the message field. Control-Command-Space opens the same picker at any time.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Channel Events") {
                Picker("Show joins, parts, quits, nickname, topic, and mode changes", selection: $state.channelEventVisibility) {
                    ForEach(IRCChannelEventVisibility.allCases) { visibility in
                        Text(visibility.label).tag(visibility)
                    }
                }
                Text(channelEventHelpText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            appIconSettings
        }
        .formStyle(.grouped)
        .padding(16)
    }

    private var safetySettings: some View {
        Form {
            Section("Links") {
                Toggle("Warn before opening links", isOn: $state.warnBeforeOpeningLinks)
                Toggle("Open links in the background", isOn: $state.opensLinksInBackground)
                Text("Links open in your default browser. Opening in the background keeps Netsplit in front. The warning can help protect you from deceptive or malicious content shared in chat.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Automatic Previews") {
                Toggle("Preview web links", isOn: $state.automaticallyPreviewsLinks)
                Toggle("Preview direct image links", isOn: $state.automaticallyPreviewsImages)
                Text("Off by default. Previewing contacts sites shared by other people and can reveal your IP address. Netsplit previews HTTPS links only, sends no cookies or saved credentials, rejects local and private network destinations, and shows at most three bounded previews per message.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("File Sharing") {
                Toggle("Receive files with DCC", isOn: $state.receivesDCCFiles)
                Toggle("Use default download folder", isOn: $state.automaticallySavesDCCFiles)
                    .disabled(!state.receivesDCCFiles)
                if state.automaticallySavesDCCFiles {
                    HStack {
                        LabeledContent(
                            "Download folder",
                            value: state.dccDownloadDirectoryDisplayPath
                        )
                        Button("Choose…", action: chooseDCCDownloadFolder)
                        if state.customDCCDownloadDirectory != nil {
                            Button("Use Downloads", action: state.resetDCCDownloadDirectory)
                        }
                    }
                    .disabled(!state.receivesDCCFiles)
                }
                Text(
                    "Every transfer still requires approval, and accepted files never overwrite "
                        + "existing files. If “Use default download folder” is off, Netsplit asks "
                        + "where to save each file. DCC is unencrypted, and direct transfers can "
                        + "reveal your IP address."
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(16)
    }

    private func chooseDCCDownloadFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose a DCC Download Folder"
        panel.message = "Accepted DCC files will be saved in this folder."
        panel.prompt = "Choose Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = state.dccDownloadDirectory
        panel.identifier = NSUserInterfaceItemIdentifier(
            "Netsplit.DCCDefaultDownloadFolderPicker"
        )
        panel.begin { response in
            guard response == .OK, let directory = panel.url else { return }
            do {
                try state.setDCCDownloadDirectory(directory)
            } catch {
                dccDownloadFolderError = error.localizedDescription
            }
        }
    }

    private var channelEventHelpText: String {
        switch state.channelEventVisibility {
        case .alwaysShow:
            return "Shows routine activity in every channel. Failed joins and kicks of you are always shown."
        case .hideInBusyChannels:
            return "Hides routine activity in channels with \(IRCChannelEventVisibility.busyChannelMemberThreshold) or more members. Failed joins, kicks of you, and your reconnects are always shown."
        case .alwaysHide:
            return "Hides routine activity in every channel. Failed joins and kicks of you are always shown."
        }
    }
}
