# Term Anywhere design

Status: first development build. See README.md for completed checks and remaining validation.

## Structure

- `App`: SwiftUI host list and forms, UIKit/SwiftTerm terminal, accessory keys, and connection state shown to the user.
- `MacApp`: native Mac configuration companion with host editors, SSH/AWS import previews, and separate credential pages. The Mac target shares the configuration store, credentials form, settings, and sync with iOS. Terminal sessions are compiled only for iOS.
- `Sources/TermCore`: saved connection models, Keychain storage, SSH session lifetime, AWS signing and SSM transport, and tmux binding detection.
- `Sources/CSSH`: a small bridge to libssh2. SSH operations run on a serial worker queue.
- `Scripts`: reproducible native dependency builds and selected-host export. The app needs no Mac process at runtime.
- `Tests`: focused protocol, binding, and credential-storage tests. A macOS connection-check executable uses the same connection code as the app.

Use SwiftTerm for terminal rendering and input-method support. Use pinned libssh2 and OpenSSL for SSH. The native build script produces libraries for iPhone, Simulator, and macOS. Keep generated dependencies and private setup files out of version control.

The public repository uses Git ignore rules to exclude common credential files and private fixtures. Ignore rules do not remove tracked files or Git history. Scan both before publication. GitHub secret scanning and push protection provide an additional check for supported secret types. Record the scope and limits in `docs/SECRET_AUDIT.md`.

## Connection paths

Direct SSH opens a TCP socket. SSM signs an AWS StartSession request, opens the returned data channel, and carries SSH bytes over a local socket pair. libssh2 consumes the same ordered byte stream in either case. The SSM adapter handles message validation, sequence numbers, acknowledgements, and bounded queues. Unsupported handshake requirements fail explicitly.

Verify the SSH host-key fingerprint before sending a private-key signature. Store trust separately from private keys. A new key needs a fingerprint decision; a changed key must stop the connection. Private keys and AWS secrets use iCloud Keychain by default, with an explicit local-storage option. No terminal content or secrets enter diagnostic logs.

## Terminal input

The terminal view owns the system input method. Marked text stays local until committed. The accessory row uses fixed Esc, Ctrl, Tab, arrow, and More controls. Ctrl is one-shot. Terminal library key methods preserve application-cursor behavior. App shortcuts use Command; Control combinations go to the terminal.

Use UIKit keyboard-aware layout and send the terminal's new row/column count to the PTY. Keep the remote host visible. Give each session its own terminal view, connection object, and tmux mapping.

## Runtime tmux adaptation

After attaching to the configured session, use a separate SSH execution channel to query the same user's tmux socket. Read the session's effective prefix and root/prefix bindings. Map only recognized built-in actions with supported key encodings. Show the resolved sequence in a dedicated tmux toolbar menu and the keyboard More menu. Put Zoom pane, Next window, and Previous window first, followed by the other detected actions. Keep prefix and refresh controls below these actions. The toolbar button is visible for a named tmux session, including with the keyboard hidden. Use the native split-rectangle symbol and the accessibility label tmux controls. Do not add a second toolbar row or change the eight keyboard accessory keys.

Resolve the exact session name from `list-sessions` to its numeric session ID. Use that ID for queries and recovery. This avoids name-prefix matches and works with the tested tmux 3.4 servers. Drain stdout and stderr on query channels and close command input. Limit the query size and duration.

Re-query on every connection and reconnection, and on manual Refresh. Do not parse `.tmux.conf`, start a file watcher, change bindings, or guess plugin scripts. Missing, ambiguous, or unsupported mappings remain unavailable. A manual prefix remains possible. Nested tmux and custom key-table chains are outside the current scope.

## Recovery

On a first connection, query the server for tmux sessions before opening the PTY. A new or unconfigured host opens a session chooser. Offer existing sessions, a plain shell, and explicit new-session creation. Save the choice per host entry. An empty name with tmuxSelectionMade=true means a remembered plain shell; an empty name with no flag means ask. A saved session that exists attaches directly. Query named sessions again during reconnection, so a session removed by a server restart opens the chooser instead of leaving the user in a failed retry loop. Recovery must attach to the existing session; it must not silently create a replacement. Keep the last terminal screen after a network interruption. Explicit Disconnect closes the local terminal view, dismisses its input and tools, and returns to Hosts. Create a fresh local session only after a new host selection. AppStore owns the selected host ID. The detail view only reads cached sessions. Closing a selected session clears navigation first, then stops its connection and input UI and removes it from the cache. Closing a different session preserves the current selection. Discard unsent keystrokes on connection loss. Retry transient failures with bounded delays while active. Stop for trust or credential decisions and explicit disconnects.

App state is independent of transient SwiftUI view creation. On return to the foreground, check the connection and reconnect if needed. Remote tmux retains remote programs; the app retains only local connection references. Closing the app's session does not kill the remote tmux session.

## iCloud configuration

Use `NSUbiquitousKeyValueStore` for this small set of settings. No CloudKit database or app server is needed. Apple limits this store to 1 MB and 1024 keys; the app leaves a margin and stops uploads above 900 KB or 1000 keys. Local saves still work. See [Apple's key-value storage guidance](https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/UserDefaults/StoringPreferenceDatainiCloud/StoringPreferenceDatainiCloud.html).

Each host has one versioned key. Terminal font size and Option-as-Meta share one preferences record. A record has a modification date and a random revision ID. The newer date wins; the revision ID breaks ties in a consistent way. Different hosts merge independently. A local edit advances beyond that record's last known date. Concurrent edits still depend on device clocks; this design has no edit-history interface.

Save the complete local configuration atomically before publishing. Merge external notifications and cached cloud records before uploading. Do not upload default preferences at first launch. Migrate the previous `hosts.json` with an old timestamp so an existing cloud edit takes priority. Keep that original file as a local migration backup. Use the versioned local file on later launches.

Store credential names, but never secret values, in configuration records. Sync credential values through the separate iCloud Keychain path below, except for explicit device-only choices. Each device makes its own fingerprint decisions. Read effective tmux bindings from the server after each connection; do not sync a stale binding cache.

Observe the key-value store's account-change notification. Pause further reads and writes when it arrives, and retain that pause across app launches. Keep local settings. An explicit merge action resumes sync. This is a guard on app writes, not a cancellation of transfers already queued by Apple. Account-switch behavior still needs a device test.

Do not gate key-value storage on `ubiquityIdentityToken`; that token describes document-container availability. Key-value storage accepts local updates and transfers them when an account becomes available. See [Apple's storage API comparison](https://developer.apple.com/library/archive/documentation/General/Conceptual/iCloudDesignGuide/Chapters/iCloudFundametals.html). `synchronize()` does not confirm that another device received data; the UI must not claim that it does. See [Apple's synchronization API](https://developer.apple.com/documentation/foundation/nsubiquitouskeyvaluestore/synchronize()).

Incoming host changes do not interrupt a live connection. Close that app session and reopen the host to use its new connection settings. Terminal preferences update the existing views. Host deletion remains outside the current interface, so no deletion records are required yet.

The Xcode entitlement enables iCloud key-value storage. Actual transfer requires a development team and a provisioning profile that permits this capability. See [Apple's iCloud setup instructions](https://developer.apple.com/documentation/xcode/configuring-icloud-services).

## Mac configuration workflow

The Mac bundle ID is `me.tianyong.term-anywhere.mac`. Its key-value store entitlement explicitly uses the iOS store, `$(TeamIdentifierPrefix)me.tianyong.term-anywhere`. Local settings reside in `~/Library/Application Support/TermAnywhere/`. Use the same host IDs as the existing Python export to avoid duplicate imports.

The import sheet lists explicit aliases in the selected SSH config. Users can type names from Include files. `/usr/bin/ssh -G -F <config> <alias>` resolves each preview, including its Include files. The app only recognizes the supported direct and SSM connection patterns; it never executes ProxyCommand text. As with normal OpenSSH config loading, a trusted local `Match exec` directive can run during resolution. Use only trusted SSH config files.

The SSH key picker opens `.ssh` and shows hidden files. An empty destination name uses the key's filename. The AWS import sheet reads static profiles, displays only their names, and saves only selected entries to the Mac Keychain. It accepts a session token but has no credential-refresh service. Imported credential values do not enter configuration records. New imports use iCloud Keychain unless the user turns off sync before import. Replacements preserve the existing storage choice, including iCloud Keychain when enabled.

Use one native Mac window. The sidebar contains SSH Keys, AWS Profiles, and Hosts. Selecting a host opens its editor; selecting a credential type opens its management page. Show sync status below the sidebar. Keep imports and Add host in the toolbar. Label shared terminal settings Mobile Terminal and host tmux settings tmux on iPhone and iPad. Save updates configuration without opening a connection. The Mac app has no terminal screen or SwiftTerm dependency. Connect opens the selected local terminal application. Shared transport code remains available to the command-line validation tool.

This personal development build runs without App Sandbox so system OpenSSH can resolve the user's existing local configuration. It is signed with hardened runtime and the iCloud entitlement. This is not a Mac App Store or notarized distribution build.

## Validation record

Implementation and validation results are in [README.md](README.md). The icon uses a mint terminal prompt and an open teal ring. Its source and design record are in [APP_ICON.md](APP_ICON.md).


## iCloud Keychain by default

Use the Security framework with two explicit storage scopes. Local queries exclude synchronizable items. On iOS, use the original app access group. On macOS, retain access to the original login Keychain so existing credentials remain readable. The shared scope uses `kSecAttrSynchronizable = true`, `kSecAttrAccessibleWhenUnlocked`, and the common access group `$(AppIdentifierPrefix)me.tianyong.term-anywhere.shared`. On macOS, this scope uses the data protection Keychain. Keep each app’s original group first in its entitlements. Read the expanded group names from Info.plist; do not hardcode a developer team in the Swift library.

Only `key:` and `aws:` items can enter the shared scope. They remain generic-password items: private-key bytes or encoded AWS credentials, including a session token when supplied. This change does not add certificate-identity import, passphrase storage, SSO, or automatic credential renewal. Server fingerprint items use the local scope.

New imports use iCloud Keychain by default. The import switches permit device-only storage for new items. Replacements preserve the effective storage choice. On launch and refresh, migrate existing local credentials unless they have an explicit device-only marker. The marker uses a separate local Keychain item under `device-only:<credential account>`; it contains no credential value and never syncs. Write this marker before saving a new device-only credential, so a failed save cannot cause a later automatic upload. The menu beside a saved credential can change its storage choice.

For migration, copy the value to the shared scope, read it back, and only then delete the local item. Never overwrite a different shared value during migration. If both scopes contain the name, use the local copy and show both locations. Keep failed migrations visible in the credential view and continue with other credentials. An explicit **Use iCloud copy on this device** action deletes the separate local copy. The user can also import the local value under another name. Existing host references still use credential names.

Replacing a saved credential preserves its effective scope. An update to a shared credential can reach other devices. To remove a credential from iCloud, first retain the effective value locally, save its device-only marker, and then delete the shared item. Enabling sync removes the marker. Confirm this action in the UI because other devices can lose access when the deletion arrives. Separate local copies remain. This operation does not revoke server access and cannot erase a copy already exported or held by an active connection.

Keychain does not provide an app-level transaction across devices. Concurrent shared edits and delivery order are controlled by Apple. A migration readback confirms a local Keychain operation, not remote delivery. The UI labels storage choice, not sync completion. Refresh the credential list on activation, on opening the credential view, or with **Refresh credentials**. Do not add polling or a custom synchronization service to the app.

Use the same Apple Account and enable Passwords & Keychain in iCloud settings on each device. iCloud Keychain manages its own account state; the configuration store’s account-change pause does not pause Keychain. Explicit device-only credentials remain local. Credentials that follow the default policy can migrate into the currently active account. An offline shared item can remain usable while Apple queues an update. Test account switching and long offline periods separately.

Apple references: [Keychain synchronization attributes](https://developer.apple.com/documentation/security/ksecattrsynchronizable), [shared access groups](https://developer.apple.com/documentation/security/sharing-access-to-keychain-items-among-a-collection-of-apps), and [macOS Keychain implementations](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains).

### Verification

`SharedAppTests/KeychainSyncTests.swift` runs in both signed app hosts. It checks legacy migration, shared updates, name collisions, identical copies, migration failure, removal from iCloud, and local fingerprint trust. The tests use synthetic values in a unique service and remove them and their local-choice markers after each test. They also check default migration, default sync, explicit local imports, and persistent device-only choices.

`KeychainTransferTests` is an opt-in test for actual delivery. Write `keychain-transfer.json` with a fresh UUID in `id` and an `operation` of `publish`, `verify`, or `cleanup`. On Mac, place it beside the built app. On iOS, copy it to the app’s Documents directory with `devicectl device copy to`. Run only `KeychainTransferTests` in the corresponding scheme. The test consumes the fixture. Publish on one device, verify on another, then run cleanup on the publisher. The test uses a separate service and synthetic key and AWS payloads. Compare decoded AWS fields because JSON field order has no meaning. It never reads the app’s real credential service. A receiver waits at most 30 seconds; a failure can mean that delivery is delayed or iCloud Keychain is unavailable.

## Mac external terminal connections

Detect Terminal and Ghostty through Launch Services at app launch and before connection. Save the chosen bundle ID in local UserDefaults. Refresh detection from Settings. If the chosen app is no longer installed, select an available supported app.

Connect saves the editor and opens system OpenSSH in that application. Use saved host fields and Keychain credentials, not a local SSH alias. OpenSSH uses its local known_hosts file and prompts for unknown fingerprints and encrypted-key passphrases in the terminal. Existing system host configuration does not override the saved host.

Create a unique temporary directory with mode 0700. Write the key and, for SSM, a dedicated AWS credentials file with mode 0600. Launch scripts contain paths, not credential values. The SSM proxy uses AWS CLI and Session Manager Plugin from the standard Homebrew locations. It selects the isolated profile and removes ambient AWS access-key variables. Shell-quote all arguments. Remove launch files when SSH exits or the script receives a termination signal. An uncatchable process kill can leave temporary files until the OS removes them. The Mac app does not track or disconnect terminal windows.

Terminal opens an executable command file through NSWorkspace. Ghostty uses its documented macOS `open -na --args -e` entry point, with arguments passed as an array and a minimal launcher environment. Hosted test environment variables prevented Ghostty from executing the command during validation; the minimal environment resolved that failure. The opt-in smoke test verifies a synthetic marker from each app, including a script path with spaces. See [Ghostty command configuration](https://ghostty.org/docs/config/reference#initial-command).

## Host row actions and removal

Use native leading-edge swipe actions for Edit and trailing-edge actions for Disconnect and Remove. The trailing edge does not allow a full-swipe action. Disconnect appears while the app has a live, connecting, or retrying session. The same actions are available in a context menu. Mac omits Disconnect because external terminal windows own their sessions.

Remove opens a confirmation dialog. Store a removal marker in the host's existing iCloud record and omit that host from the visible list. A removal marker takes priority over edits to the same ID, including edits made offline with a later timestamp. Keep the marker so delayed records cannot restore the host. Close matching in-app sessions when a removal arrives. Credentials and remote tmux sessions remain. All devices must use a version that understands removal markers.

## Duplicate hosts

Place Duplicate after Edit on the leading swipe edge and in the context menu. Open a new editor with a fresh host ID and a Copy name suffix. Keep endpoint, SSH key name, AWS profile name, socket, and prefix settings. Clear the tmux session so the user can choose it independently. Cancel makes no saved change. Save creates a separate synced record. Show the session name in each host row on Mac, iPhone, and iPad.

## Saved host order

Use native list dragging. On iPhone and iPad, Reorder hosts in the Hosts menu shows drag handles; Done exits reorder mode. On Mac, drag within the Hosts section. Disable moving while search filters the list.

Store the ordered host IDs in a separate iCloud record. Merge this record by revision and timestamp. Ignore IDs for removed hosts and append newly received hosts after the saved order. Changing order does not change a host's connection settings or interrupt its terminal.

## tmux selection flow

Use a separate SSH exec channel to list sessions on the configured socket. A marker distinguishes tmux unavailable from an empty session list. Query failure permits cancel and retry or an explicit plain shell. Never type the query into the terminal channel.

The picker waits before PTY attachment. Cancel resumes the waiting task with cancellation and closes the local screen. Network loss also releases the waiting picker. Switching sessions closes the connection but keeps its visible terminal coordinator. Save only the selected tmux fields onto the latest host record, so a simultaneous configuration edit is not overwritten. Refresh effective shortcut mappings after attachment and reconnection.

The Mac editor can reset the mobile selection. An external Mac terminal opens a plain shell when its session field is empty; the in-app chooser is for iPhone and iPad.

## Connected terminal layout

After host selection, show the terminal detail at full width. The native sidebar control returns to the host list. Explicit disconnect shows Hosts again. Keep the host and session in one navigation bar, with keyboard, tmux, and general tools controls. Place connection status, errors, and recovery controls in a translucent overlay across the terminal area while disconnected or connecting. Use a 25-percent system-background tint without a full-screen blur, so terminal text remains readable. Center the controls in a compact native material panel and limit their content width. Permit scrolling for long errors, large text, and passphrase entry in landscape. Keep the terminal mounted at the same size below the overlay; connection status must not change the PTY dimensions. Remove the overlay when connected. Use an opaque system background when Reduce Transparency is enabled. Keep the navigation controls available. Keep Esc, Ctrl, Tab, arrows, and More above the software keyboard. The dedicated tmux menu also serves hardware keyboard users. Do not cover connected terminal output with floating controls.

## iPhone orientation

When a connected terminal is visible on iPhone, request landscape once through UIWindowScene.requestGeometryUpdate. The terminal wrapper observes the session so connection-state changes reach UIKit. Wait for an active navigation transition and defer the request until SwiftUI completes its view update. A request made during that update can fail with a temporary portrait-only restriction. Do not lock orientation. Keep the orientation request on the session because rotation can rebuild the view controller on a large iPhone. Return to the previous orientation after explicit disconnect. Do not request an orientation change on iPad. Use Apple's [window geometry API](https://developer.apple.com/documentation/uikit/uiwindowscene/requestgeometryupdate(_:errorhandler:)); the system decides whether it can apply the request.

## iCloud notification delivery

Apple can deliver key-value store notifications on a background queue. The Objective-C notification entry point extracts only the change reason, then schedules handling on MainActor. All configuration merges and published state changes use that actor. This prevents a lock cycle between Combine and SwiftUI when a cloud update arrives during a window update. A hosted regression test posts a synthetic notification from a background task and checks the publication thread.

## Appearance

Settings offers System, Light, and Dark. System is the default for new and older configuration files. Store the choice in the existing synced preferences record. Apply it to the Mac main window and Settings, and to the mobile interface and terminal. System follows each device's current appearance. Resolve native terminal foreground, background, cursor, and keyboard colors when the preference or system appearance changes. Keep the terminal buffer and connection. External Mac terminals retain their own appearance settings.

## Keyboard dismissal

Place a 44-point glass button four points above the right edge of the system keyboard. Use the keyboard frame and safe area to position the button. Leave the rest of the row available to the terminal. Keep the floating keys clear of the button. If an undocked keyboard is too close to the top edge, put the button below it. Keep this action independent of the floating keys and the connection overlay. The floating keyboard control and sidebar can restore input. When the terminal loses its live connection, clear pending focus, resign first responder and reset modifiers and key repeat. Restore inherited keyboard focus only when the new tab is live and on screen. Keep the PTY grid size fixed.

## Multiple terminal tabs

Keep one host configuration and a local list of open tabs. Each tab owns its SSH connection, terminal buffer, input state, and tmux selection. The header shows the current session and tab count. Tap it to open the session panel. Use a trailing overlay on a landscape iPhone, a sheet on a portrait iPhone, and a popover on iPad. The panel does not add a permanent tab strip or change the terminal width. Rows show the session name, status, current selection, and Close control.

Open session reads the connected server through its separate query channel. Select an existing tab when that session is already open. New session creates a tab after name validation. New tabs use the endpoint that supplied the list; a cloud edit must not redirect that operation. Save the last selected connected session through the existing host record. Open tabs, connections, and output stay local and do not survive app termination.

Switch tabs without closing their connections. Restore the keyboard's visible or hidden state. Command-Option-Left and Command-Option-Right select adjacent tabs. Closing one tab selects a remaining tab; closing the last tab returns to Hosts. The host-row Disconnect action closes all local tabs for that host. No Close action kills a remote tmux session. Tab operations do not change tmux windows or panes.

## Touch scrolling

See [Terminal input and touch scrolling](docs/TERMINAL_INPUT.md) for the diagnosis and input contract. A direct vertical pan uses the remote route only when required. The native scroll view retains normal output scrolling. Active text selection takes precedence. Application mouse mode produces wheel events at the touch location. A configured tmux tab without mouse reporting queries its exact session and active pane, then uses copy-mode commands for history. An alternate-screen application uses cursor input. The app does not change the server's tmux options or depend on a fixed prefix key. Remote requests are bounded, serialized, and cancelled when their input context ends.

## Mouse taps and local selection

Follow the effective mouse mode reported by the remote application. Do not block mouse input globally or change the server configuration. A direct tap sends a press and release at its terminal cell, using the negotiated mouse encoding. X10 mode sends a press only. This route does not require keyboard focus and keeps a hidden keyboard hidden. When mouse mode is off, retain native tap-to-type behavior.

The mouse tap waits for a vertical pan or long press to fail. Native tap handlers wait for the mouse tap to fail, so the same touch is not sent twice. Long press retains the native selection menu. While local text selection is active, suppress remote taps and scrolling; preserve that selection during output. A tap dismisses an open selection menu without sending a mouse click. Resume mouse handling when local selection ends.
