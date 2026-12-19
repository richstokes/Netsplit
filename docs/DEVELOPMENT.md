# Development and tests

Open `Netsplit/Netsplit.xcodeproj` and use the shared **Netsplit** scheme. Its
normal **Run** action (Command-R) builds and launches the app. **Test**
(Command-U) runs the focused regression suite using the shared `NetsplitCore`
test plan.

Debug builds use the separate `richstokes.irc.debug` app identity, preferences
container, and Keychain service. They start with their own settings. App Store
archives keep the production identity, `richstokes.irc`.
When switching from an older checkout, use **Product → Clean Build Folder**
before testing so Xcode also refreshes its cached test-host identity.

Test-host app states use a fresh disposable preferences suite and in-memory
credentials by default. Tests that need seeded preferences must inject their own
suite. Never use `UserDefaults.standard` or override its argument domain for test
fixtures: volatile read overrides do not stop app code from writing persistent
preferences. Run local probes with the Debug configuration; do not launch a
Release build against live settings to test fixture data.

State ownership follows its lifetime. `IRCAppState` coordinates user actions
and protocol events; `IRCConversationStore` owns transcripts, drafts, composer
history, and conversation removal. `IRCChannelState` keeps reconnect information
separate from live membership and ban requests. `IRCServerSession` owns registration,
on-connect sequencing, and `IRCServerRequests`, so transport replacement retires
all request correlation together. `IRCChannelDirectory` owns LIST staging and
caching, and `IRCDCCCoordinator` owns file-offer and receiver lifetimes.

Disconnect retains conversations but resets their live channel state. Closing a
conversation removes its entire record; deleting a server removes all its
records, including its server transcript. Transcript and member changes use
conversation-scoped revision signals; sidebar, topic, and request-presentation
changes notify the app's observers. Keep those publication boundaries when
adding state so message traffic does not redraw the entire workspace.
