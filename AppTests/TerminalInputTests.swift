import XCTest
import SwiftUI
import SwiftTerm
import TermCore
@testable import TermAnywhere

@MainActor final class TerminalInputTests: XCTestCase {
    func testTmuxVersionResponseCannotBecomeShellInput() throws {
        let store = AppStore(); store.configuration.onChange = nil
        let tmux = TerminalSession(host: Host(name: "Tmux", address: "example.invalid", tmuxSession: "test"), store: store)
        let plain = TerminalSession(host: Host(name: "Shell", address: "example.invalid"), store: store)
        defer { tmux.disconnect(); plain.disconnect() }
        let output = InputRecorder()
        tmux.terminal.terminalDelegate = output
        plain.terminal.terminalDelegate = output
        plain.terminal.feed(text: "\u{1b}[>0q")
        XCTAssertTrue(String(decoding: output.data, as: UTF8.self).contains("SwiftTerm"))
        output.data = Data()
        for fragment in ["\u{1b}[", ">", "0", "q"] { tmux.terminal.feed(text: fragment) }
        XCTAssertTrue(output.data.isEmpty, "Optional tmux version replies must not enter the SSH input queue")
        tmux.terminal.feed(text: "\u{1b}[6n")
        XCTAssertEqual(String(decoding: output.data, as: UTF8.self), "\u{1b}[1;1R", "Cursor reports must still work")
        output.data = Data()
        tmux.terminal.send(txt: "SwiftTerm 1.20.0")
        XCTAssertEqual(String(decoding: output.data, as: UTF8.self), "SwiftTerm 1.20.0", "User text must never be filtered")
    }
    func testOnlyTheVisibleLiveTmuxSessionCanClaimDeviceSize() throws {
        let store = AppStore(); store.configuration.onChange = nil
        let first = Host(name: "First", address: "example.invalid", tmuxSession: "first")
        let second = Host(name: "Second", address: "example.invalid", tmuxSession: "second")
        let plain = Host(name: "Plain", address: "example.invalid")
        store.hosts = [first, second, plain]
        defer { for host in [first, second, plain] { store.closeSession(host.id) } }
        store.selectHost(first.id)
        let firstSession = try XCTUnwrap(store.sessions[first.id])
        XCTAssertFalse(firstSession.ownsTmuxFocus)
        firstSession.isLive = true
        XCTAssertTrue(firstSession.ownsTmuxFocus)
        store.selectHost(second.id)
        let secondSession = try XCTUnwrap(store.sessions[second.id]); secondSession.isLive = true
        XCTAssertFalse(firstSession.ownsTmuxFocus)
        XCTAssertTrue(secondSession.ownsTmuxFocus)
        store.selectHost(plain.id)
        store.sessions[plain.id]?.isLive = true
        XCTAssertFalse(store.sessions[plain.id]!.ownsTmuxFocus)
        XCTAssertFalse(secondSession.ownsTmuxFocus)
    }
    func testFunctionKeyEncoding() {
        let plain = ["OP", "OQ", "OR", "OS", "[15~", "[17~", "[18~", "[19~", "[20~", "[21~", "[23~", "[24~"]
        for (index, key) in FloatingTerminalKey.functionKeys.enumerated() {
            XCTAssertEqual(key.sequence(modifiers: [], applicationCursor: false), "\u{1b}" + plain[index])
            XCTAssertEqual(key.sequence(modifiers: [], applicationCursor: true), "\u{1b}" + plain[index])
            XCTAssertEqual(key.sequence(modifiers: [], applicationCursor: false, event: 3), "")
            let ending = index < 4 ? "1;8" + ["P", "Q", "R", "S"][index] : String(plain[index].dropFirst().dropLast()) + ";8~"
            XCTAssertEqual(key.sequence(modifiers: [.shift, .alt, .control], applicationCursor: false), "\u{1b}[" + ending)
        }
        XCTAssertEqual(FloatingTerminalKey.f3.sequence(modifiers: [], applicationCursor: false, flags: [.disambiguate]), "\u{1b}[13~")
        XCTAssertEqual(FloatingTerminalKey.f1.sequence(modifiers: [.shift], applicationCursor: false, flags: [.disambiguate, .reportEvents], event: 3), "\u{1b}[1;2:3P")
        XCTAssertEqual(FloatingTerminalKey.f12.sequence(modifiers: [.control], applicationCursor: false, flags: [.reportEvents], event: 3), "\u{1b}[24;5:3~")
    }
    func testExpandedKeyEncodingAndCombinedModifiers() {
        let cases: [(FloatingTerminalKey, String)] = [(.tab, "\t"), (.home, "\u{1b}[H"), (.end, "\u{1b}[F"),
            (.pageUp, "\u{1b}[5~"), (.pageDown, "\u{1b}[6~"), (.newline, "\n"), (.interrupt, "\u{3}")]
        for (key, bytes) in cases {
            XCTAssertEqual(key.sequence(modifiers: [], applicationCursor: false), bytes)
            XCTAssertEqual(key.sequence(modifiers: [], applicationCursor: false, event: 3), "")
        }
        XCTAssertEqual(FloatingTerminalKey.tab.sequence(modifiers: .shift, applicationCursor: false), "\u{1b}[Z")
        XCTAssertEqual(FloatingTerminalKey.left.sequence(modifiers: .control, applicationCursor: false), "\u{1b}[1;5D")
        XCTAssertEqual(FloatingTerminalKey.right.sequence(modifiers: [.control, .shift], applicationCursor: false), "\u{1b}[1;6C")
        XCTAssertEqual(FloatingTerminalKey.home.sequence(modifiers: [], applicationCursor: true), "\u{1b}OH")
        XCTAssertEqual(FloatingTerminalKey.pageDown.sequence(modifiers: .alt, applicationCursor: false), "\u{1b}[6;3~")
        XCTAssertEqual(FloatingTerminalKey.tab.sequence(modifiers: .shift, applicationCursor: false, flags: [.disambiguate, .reportEvents], event: 3), "\u{1b}[9;2:3u")
        XCTAssertEqual(FloatingTerminalKey.newline.sequence(modifiers: [], applicationCursor: false, flags: .disambiguate), "\u{1b}[106;5u")
    }
    func testFloatingModifiersReachSoftwareKeyboardWithoutChangingComposition() {
        let view = SafeTerminalView(frame: CGRect(x: 0, y: 0, width: 700, height: 400))
        view.inputAccessoryView = nil
        let input = FloatingKeyInput(); input.enabled = true; view.floatingInput = input
        let output = InputRecorder(); view.terminalDelegate = output
        func tap(_ modifier: FloatingModifiers) { input.modifierDown(modifier); input.modifierUp(modifier) }
        tap(.control); view.insertText("c"); view.insertText("x")
        tap(.alt); view.insertText("b")
        tap(.control); tap(.alt); view.insertText("c")
        input.modifierDown(.control); view.insertText("a"); view.insertText("e"); input.modifierUp(.control)
        XCTAssertEqual(output.data, Data([3, 120, 27, 98, 27, 3, 1, 5]))
        XCTAssertTrue(input.modifiers.isEmpty)
        XCTAssertFalse(view.controlModifier); XCTAssertFalse(view.metaModifier)
        output.data = Data()
        tap(.control)
        view.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0))
        XCTAssertTrue(output.data.isEmpty); XCTAssertEqual(view.compositionText, "ni")
        XCTAssertTrue(input.modifiers.isEmpty)
        view.insertText("你")
        XCTAssertEqual(output.data, Data("你".utf8))
        output.data = Data()
        tap(.shift); view.insertText("\n")
        XCTAssertEqual(output.data, Data([10]), "Shift+Return must insert a newline, not submit")
        view.feed(text: "\u{1b}[>9u")
        output.data = Data(); tap(.control); view.insertText("r")
        XCTAssertEqual(output.data, Data("\u{1b}[114;5u".utf8))
    }
    func testFloatingPasteIsALocalActionAndClearsModifiers() {
        let input = FloatingKeyInput(); input.enabled = true
        var pastes = 0, emitted = 0
        input.paste = { pastes += 1 }
        input.emit = { _, _, _ in emitted += 1 }
        input.modifierDown(.alt); input.modifierUp(.alt)
        input.pasteFromClipboard(); XCTAssertEqual(pastes, 1); XCTAssertTrue(input.modifiers.isEmpty)
        XCTAssertEqual(emitted, 0, "Local actions must not send keys to the remote application")
        input.enabled = false; input.pasteFromClipboard()
        XCTAssertEqual(pastes, 1)
    }
    func testFloatingKeysEncodeArrowsShiftEscapeAndNegotiatedModes() {
        let store = AppStore(); store.configuration.onChange = nil
        let session = TerminalSession(host: Host(name: "Keys", address: "example.invalid"), store: store)
        let previous = UserDefaults.standard.object(forKey: "floatingKeys.visible")
        defer { session.disconnect(); UserDefaults.standard.set(previous, forKey: "floatingKeys.visible") }
        session.setFloatingKeysVisible(true); session.isLive = true
        let output = InputRecorder(); session.terminal.terminalDelegate = output
        let input = session.floatingKeyInput
        for key: FloatingTerminalKey in [.up, .down, .left, .right, .escape] { input.press(key); input.release() }
        XCTAssertEqual(String(decoding: output.data, as: UTF8.self), "\u{1b}[A\u{1b}[B\u{1b}[D\u{1b}[C\u{1b}")
        output.data = Data()
        input.shiftDown(); input.shiftUp()
        XCTAssertTrue(input.shifted)
        input.press(.up); input.release()
        XCTAssertFalse(input.shifted)
        input.press(.up); input.release()
        input.shiftDown(); input.press(.left); input.release(); input.press(.right); input.release(); input.shiftUp()
        XCTAssertFalse(input.shifted)
        XCTAssertEqual(String(decoding: output.data, as: UTF8.self), "\u{1b}[1;2A\u{1b}[A\u{1b}[1;2D\u{1b}[1;2C")
        output.data = Data()
        session.terminal.feed(text: "\u{1b}[?1h")
        input.press(.down); input.release()
        XCTAssertEqual(String(decoding: output.data, as: UTF8.self), "\u{1b}OB")
        output.data = Data()
        session.terminal.feed(text: "\u{1b}[>3u")
        input.press(.escape); input.release()
        XCTAssertEqual(String(decoding: output.data, as: UTF8.self), "\u{1b}[27;1u\u{1b}[27;1:3u")
        XCTAssertFalse(session.terminal.isFirstResponder, "Floating keys must not open the software keyboard")
    }
    func testFloatingArrowRepeatStopsOnReleaseHideBackgroundAndDisconnect() async throws {
        let store = AppStore(); store.configuration.onChange = nil
        let session = TerminalSession(host: Host(name: "Repeat", address: "example.invalid"), store: store)
        let previous = UserDefaults.standard.object(forKey: "floatingKeys.visible")
        defer { session.disconnect(); UserDefaults.standard.set(previous, forKey: "floatingKeys.visible") }
        session.setFloatingKeysVisible(true); session.isLive = true
        let output = InputRecorder(); session.terminal.terminalDelegate = output
        let input = session.floatingKeyInput
        input.press(.down)
        try await Task.sleep(for: .milliseconds(510))
        XCTAssertGreaterThanOrEqual(output.data.count, 6)
        input.release()
        let afterRelease = output.data
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(output.data, afterRelease)
        for stop in [{ session.setFloatingKeysVisible(false) }, { session.prepareForBackground() }, { session.disconnect() }] {
            input.modifierDown(.control); input.modifierUp(.control)
            input.modifierDown(.alt); input.modifierUp(.alt)
            input.shiftDown(); input.shiftUp(); input.press(.up)
            stop()
            let stopped = output.data
            try await Task.sleep(for: .milliseconds(450))
            XCTAssertEqual(output.data, stopped)
            XCTAssertFalse(input.shifted)
            XCTAssertTrue(input.modifiers.isEmpty)
            session.setFloatingKeysVisible(true)
        }
        let disconnected = output.data
        input.press(.escape); input.release()
        XCTAssertEqual(output.data, disconnected)
    }
    func testFloatingPaletteStaysInsideBoundsAndAboveKeyboard() {
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 400)
        let keyboard = CGRect(x: 0, y: 240, width: 800, height: 160)
        let origin = FloatingKeyPalette.constrainedOrigin(CGPoint(x: 900, y: 800), in: bounds, avoiding: keyboard)
        let rect = CGRect(origin: origin, size: FloatingKeyPalette.paletteSize)
        XCTAssertTrue(bounds.contains(rect))
        XCTAssertLessThanOrEqual(rect.maxY, keyboard.minY)
        XCTAssertEqual(FloatingKeyPalette.constrainedOrigin(CGPoint(x: -100, y: -200), in: bounds), .zero)
    }
    func testFloatingPaletteVisibilityAndNativeButtonsPreserveTerminalGrid() async throws {
        let store = AppStore(); store.configuration.onChange = nil
        let previous = UserDefaults.standard.object(forKey: "floatingKeys.visible")
        UserDefaults.standard.removeObject(forKey: "floatingKeys.visible")
        let session = TerminalSession(host: Host(name: "Palette", address: "example.invalid"), store: store)
        session.hasStarted = true; session.isLive = true
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        let controller = TerminalCoordinator(session: session); session.coordinator = controller
        window.rootViewController = controller; window.makeKeyAndVisible()
        defer { session.disconnect(); window.isHidden = true; window.rootViewController = nil; UserDefaults.standard.set(previous, forKey: "floatingKeys.visible") }
        try await Task.sleep(for: .milliseconds(300))
        let palette = try XCTUnwrap(controller.keyPalette)
        XCTAssertFalse(palette.isHidden)
        let rows = session.terminal.getTerminal().rows, cols = session.terminal.getTerminal().cols
        func buttons(_ view: UIView) -> [UIButton] { view.subviews.flatMap { ($0 as? UIButton).map { [$0] } ?? buttons($0) } }
        let all = buttons(palette)
        XCTAssertEqual(all.count, 11)
        XCTAssertTrue(all.allSatisfy { $0.bounds.width >= 44 && $0.bounds.height >= 44 })
        let more = try XCTUnwrap(all.first { $0.accessibilityIdentifier == "terminal.key.more" })
        XCTAssertEqual(more.menu?.children.map(\.title), ["Home", "End", "Page Up", "Page Down", "Alt / Meta", "New line (Ctrl+J)", "Ctrl+C", "Paste", "F1–F12"])
        let functions = try XCTUnwrap(more.menu?.children.last as? UIMenu)
        XCTAssertEqual(functions.children.map(\.title), (1...12).map { "F\($0)" })
        var sidebarOpens = 0
        controller.showSessions = { sidebarOpens += 1 }
        let sidebar = try XCTUnwrap(all.first { $0.accessibilityIdentifier == "terminal.sessions" })
        sidebar.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(sidebarOpens, 1)
        let keyboard = try XCTUnwrap(all.first { $0.accessibilityIdentifier == "terminal.keyboard.toggle" })
        session.hideKeyboard()
        keyboard.sendActions(for: .primaryActionTriggered)
        XCTAssertTrue(session.terminal.isFirstResponder)
        try await Task.sleep(for: .milliseconds(400))
        // External keyboards can suppress the software keyboard notification.
        NotificationCenter.default.post(name: UIResponder.keyboardWillShowNotification, object: nil)
        XCTAssertTrue(session.keyboardVisible)
        controller.updateKeyboardViewport()
        XCTAssertEqual(keyboard.accessibilityLabel, session.keyboardVisible ? "Hide keyboard" : "Show keyboard")
        keyboard.sendActions(for: .primaryActionTriggered)
        XCTAssertFalse(session.terminal.isFirstResponder)
        XCTAssertFalse(session.keyboardVisible)
        let output = InputRecorder(); session.terminal.terminalDelegate = output
        let esc = try XCTUnwrap(all.first { $0.accessibilityIdentifier == "terminal.key.escape" })
        esc.sendActions(for: .touchDown); esc.sendActions(for: .touchUpInside); esc.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(output.data, Data([27]), "A normal native tap must send Escape only once")
        session.terminal.feed(text: "Floating controls leave all terminal rows available.\r\n")
        let picture = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        let attachment = XCTAttachment(image: picture); attachment.name = "Expanded floating palette"; attachment.lifetime = .keepAlways; add(attachment)
        session.setFloatingKeysVisible(false); controller.updateKeyboardViewport()
        XCTAssertTrue(palette.isHidden)
        session.setFloatingKeysVisible(true); controller.updateKeyboardViewport()
        XCTAssertFalse(palette.isHidden)
        XCTAssertEqual(session.terminal.getTerminal().rows, rows)
        XCTAssertEqual(session.terminal.getTerminal().cols, cols)
    }
    func testPreparedPaneLayoutIsReusedAndDiscardedOnModeExit() async throws {
        let store = AppStore(); store.configuration.onChange = nil
        let host = Host(name: "Resize fixture", address: "example.invalid", username: "fixture", keyID: "missing", tmuxSession: "fixture")
        let session = TerminalSession(host: host, store: store)
        let view = try XCTUnwrap(session.terminal as? SafeTerminalView)
        defer { session.disconnect() }
        session.isLive = true
        view.feed(text: "\u{1b}[?1002h")
        view.setPaneResizeMode(true)
        let grid = view.getTerminal()
        let split = grid.cols / 2
        var reads = 0
        session.preparePaneResizeLayout {
            reads += 1
            try? await Task.sleep(for: .milliseconds(50))
            return "0|0|\(split)|\(grid.rows - 1)|\(grid.cols)|\(grid.rows - 1)|bottom|0"
        }
        XCTAssertTrue(session.isPreparingPaneResize)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(reads, 1)
        XCTAssertFalse(session.isPreparingPaneResize)
        for _ in 0..<5 { let border = await session.resolvePaneBorder(near: .zero); XCTAssertNotNil(border) }
        XCTAssertEqual(reads, 1, "Prepared drags must not trigger another SSH layout read")
        session.finishPaneResize()
        let discarded = await session.resolvePaneBorder(near: .zero)
        XCTAssertNil(discarded)
    }
    func testResizeDragHoldsViewportPositionUntilRelease() async throws {
        let store = AppStore(); store.configuration.onChange = nil
        let host = Host(name: "Viewport fixture", address: "example.invalid", username: "fixture", keyID: "missing")
        let session = TerminalSession(host: host, store: store)
        let controller = TerminalCoordinator(session: session); controller.loadViewIfNeeded()
        let view = try XCTUnwrap(session.terminal as? SafeTerminalView)
        view.frame = CGRect(x: 0, y: 0, width: 390, height: 300)
        view.feed(text: "\u{1b}[?1002h")
        view.resolveResizeStart = { $0 }; view.paneResizeAvailable = true
        view.setPaneResizeMode(true)
        view.beginMouseDrag(at: .zero)
        try await Task.sleep(for: .milliseconds(20))
        view.transform = CGAffineTransform(translationX: 0, y: -80)
        view.feed(text: "\u{1b}[1;1H")
        controller.updateKeyboardViewport()
        XCTAssertEqual(view.transform.ty, -80)
        view.endMouseDrag()
        controller.updateKeyboardViewport()
        XCTAssertEqual(view.transform, .identity)
        session.disconnect()
    }
    func testEmptyWorkspaceShowsHostsOnLaunchAndAfterDisconnect() async throws {
        let store = AppStore(); store.configuration.onChange = nil
        let host = Host(name: "Navigation fixture", address: "example.invalid", username: "fixture", keyID: "missing-fixture")
        store.hosts = [host]
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        let controller = UIHostingController(rootView: HostListView().environmentObject(store))
        window.rootViewController = controller; window.makeKeyAndVisible()
        defer { store.closeSession(host.id); window.isHidden = true; window.rootViewController = nil }
        func split(in controller: UIViewController) -> UISplitViewController? {
            if let value = controller as? UISplitViewController { return value }
            return controller.children.compactMap { split(in: $0) }.first
        }
        try await Task.sleep(for: .milliseconds(500))
        let navigation = try XCTUnwrap(split(in: controller))
        XCTAssertFalse(navigation.isCollapsed)
        XCTAssertEqual(navigation.displayMode, .oneOverSecondary, "Hosts must open over the empty workspace")
        let session = store.session(for: host); session.hasStarted = true; session.isLive = true
        store.selectHost(host.id)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(navigation.displayMode, .secondaryOnly, "Selecting a host hides navigation")
        store.closeSession(host.id)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertNil(store.selectedHostID)
        XCTAssertEqual(navigation.displayMode, .oneOverSecondary, "Disconnect returns to Hosts")
    }
    func testAppKeepsScreenAwakeOnlyWhileActive() async throws {
        let store = AppStore(); store.configuration.onChange = nil
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        let previous = UIApplication.shared.isIdleTimerDisabled
        let controller = UIHostingController(rootView: HostListView().environmentObject(store).environment(\.scenePhase, .active))
        window.rootViewController = controller; window.makeKeyAndVisible()
        defer {
            window.isHidden = true; window.rootViewController = nil
            UIApplication.shared.isIdleTimerDisabled = previous
        }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled, "Initial active appearance must prevent auto-lock")
        for phase in [ScenePhase.inactive, .background, .active] {
            controller.rootView = HostListView().environmentObject(store).environment(\.scenePhase, phase)
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertEqual(UIApplication.shared.isIdleTimerDisabled, phase == .active)
        }
    }
    func testBackgroundTimeIsBoundedAndDoesNotDisconnectOrReplayInput() {
        let store = AppStore(); store.configuration.onChange = nil
        let host = Host(name: "Background fixture", address: "example.invalid", username: "fixture", keyID: "missing-fixture")
        let session = store.session(for: host)
        defer { store.closeSession(host.id) }
        session.prepareForBackground()
        XCTAssertEqual(session.backgroundTask, .invalid, "Idle hosts need no background time")
        session.isLive = true; session.hasStarted = true
        session.terminal.feed(text: "Keep this remote output")
        let output = session.terminal.getTerminal().getBufferAsData()
        session.prepareForBackground()
        let task = session.backgroundTask
        XCTAssertNotEqual(task, .invalid)
        session.prepareForBackground()
        XCTAssertEqual(session.backgroundTask, task, "Inactive and background must share one task")
        session.endBackgroundTime() // The OS expiration handler uses this same path.
        XCTAssertEqual(session.backgroundTask, .invalid)
        XCTAssertTrue(session.isLive, "Expiry must not force-close a potentially live socket")
        session.prepareForBackground()
        XCTAssertEqual(session.backgroundTask, .invalid, "Do not renew after expiration in the same background period")
        session.resume()
        session.prepareForBackground()
        XCTAssertNotEqual(session.backgroundTask, .invalid, "A later foreground/background cycle gets a new request")
        session.resume()
        XCTAssertEqual(session.backgroundTask, .invalid)
        XCTAssertEqual(session.terminal.getTerminal().getBufferAsData(), output)
        session.prepareForBackground()
        session.disconnect()
        XCTAssertEqual(session.backgroundTask, .invalid)
        XCTAssertFalse(session.isLive)
    }
    func testPhoneOrientationIsFixedAndPadRemainsUnrestricted() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Text("Orientation fixture"))
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        try await Task.sleep(for: .milliseconds(500))
        let supported = UIApplication.shared.supportedInterfaceOrientations(for: window)
        if scene.traitCollection.userInterfaceIdiom == .phone {
            XCTAssertEqual(supported, .landscapeRight)
            XCTAssertEqual(scene.effectiveGeometry.interfaceOrientation, .landscapeRight)
            for mask in [UIInterfaceOrientationMask.portrait, .landscapeLeft] {
                let rejected = expectation(description: "Reject unsupported orientation")
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in rejected.fulfill() }
                await fulfillment(of: [rejected], timeout: 3)
                XCTAssertEqual(scene.effectiveGeometry.interfaceOrientation, .landscapeRight)
            }
        } else {
            XCTAssertEqual(supported, .all, "Keep all four iPad orientations available")
        }
    }
    func testConnectionOverlayPreservesTerminalGeometryAndOutput() async throws {
        try await checkConnectionOverlay(appearance: .light)
    }
    func testDarkConnectionOverlayPreservesTerminalGeometryAndOutput() async throws {
        try await checkConnectionOverlay(appearance: .dark)
    }
    private func checkConnectionOverlay(appearance: AppAppearance) async throws {
        let store = AppStore(); store.configuration.onChange = nil
        let host = Host(name: "Connection overlay", address: "example.invalid", username: "fixture", keyID: "missing-fixture")
        let session = store.session(for: host); session.hasStarted = true; session.isLive = true
        var preferences = store.preferences; preferences.appearance = appearance
        session.applyPreferences(preferences)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        let content = NavigationStack { TerminalScreen(session: session, onDisconnect: {}) }
        let controller = UIHostingController(rootView: content.preferredColorScheme(appearance == .dark ? .dark : .light))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { store.closeSession(host.id); window.isHidden = true; window.rootViewController = nil }
        try await Task.sleep(for: .milliseconds(900))
        session.hideKeyboard()
        session.terminal.feed(text: (1...12).map { "Job \($0): completed — previous terminal output stays in place\r\n" }.joined() + "$ ")
        try await Task.sleep(for: .milliseconds(200))
        let bounds = session.terminal.bounds
        let rows = session.terminal.getTerminal().rows, cols = session.terminal.getTerminal().cols
        let output = session.terminal.getTerminal().getBufferAsData()
        for state in ["Connection lost", "Connecting…", "Needs attention", "Connected"] {
            session.status = state; session.isLive = state == "Connected"
            session.isConnecting = state == "Connecting…"
            session.error = state == "Connection lost" ? "The network connection was interrupted." : nil
            session.showingPassphrase = state == "Needs attention"
            try await Task.sleep(for: .milliseconds(600))
            XCTAssertEqual(session.terminal.bounds, bounds, "Connection controls must not resize the terminal")
            XCTAssertEqual(session.terminal.getTerminal().rows, rows)
            XCTAssertEqual(session.terminal.getTerminal().cols, cols)
            XCTAssertEqual(session.terminal.getTerminal().getBufferAsData(), output)
            if state == "Connection lost" || state == "Needs attention" {
                let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
                let attachment = XCTAttachment(image: image); attachment.name = appearance.title + " " + state + " overlay"; attachment.lifetime = .keepAlways; add(attachment)
            }
        }
        // Finish the fixture's UI cleanup before the next test starts.
        store.closeSession(host.id); window.isHidden = true; window.rootViewController = nil
        try await Task.sleep(for: .milliseconds(500))
    }
    func testKeyboardHasNoShortcutRowWithTmuxSession() async throws {
        let store = AppStore(); store.configuration.onChange = nil
        var host = Host(name: "Terminal tools", address: "example.invalid", username: "fixture", keyID: "missing-fixture")
        host.tmuxSession = "work"
        let session = store.session(for: host); session.hasStarted = true
        session.isLive = true; session.status = "Connected"
        session.bindings = TmuxBindings(prefix: "C-a", listing: """
        bind-key -T prefix N next-window
        bind-key -T root M-p previous-window
        bind-key -T prefix Z resize-pane -Z
        """)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: NavigationStack {
            TerminalScreen(session: session, onDisconnect: {})
        })
        window.makeKeyAndVisible()
        defer { store.closeSession(host.id); window.isHidden = true; window.rootViewController = nil }
        try await Task.sleep(for: .milliseconds(600))
        session.hideKeyboard()
        session.terminal.feed(text: "tmux work: use the toolbar to zoom panes or change windows\r\n$ ")
        XCTAssertNil(session.terminal.inputAccessoryView)
        XCTAssertTrue(try XCTUnwrap(session.coordinator).hideKeyboardButton.isHidden)
        XCTAssertEqual(Array(session.bindings?.shortcuts.prefix(3).map(\.title) ?? []), ["Zoom pane", "Next window", "Previous window"])
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        let attachment = XCTAttachment(image: image); attachment.name = "Dedicated tmux toolbar"; attachment.lifetime = .keepAlways; add(attachment)
    }
    func testKeyboardCanHideAndReturnWithoutClosingTheSession() async throws {
        let store = AppStore(); store.configuration.onChange = nil
        let host = Host(name: "Keyboard fixture", address: "example.invalid", username: "fixture", keyID: "missing-fixture")
        store.hosts = [host]; store.selectHost(host.id)
        let session = try XCTUnwrap(store.sessions[host.id]); session.hasStarted = true; session.isLive = true
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        let controller = UIHostingController(rootView: NavigationStack {
            TerminalScreen(session: session, onDisconnect: { store.closeSession(host.id) })
        })
        window.rootViewController = controller; window.makeKeyAndVisible()
        defer { store.closeSession(host.id); window.isHidden = true; window.rootViewController = nil }
        try await Task.sleep(for: .milliseconds(1000))
        session.terminal.feed(text: "Read this output with the keyboard hidden\r\n$ " + "\u{1b}[999;1H")
        let stableSize = session.terminal.bounds.size
        let stableRows = session.terminal.getTerminal().rows
        let stableCols = session.terminal.getTerminal().cols
        let stableOutput = session.terminal.getTerminal().getBufferAsData()
        session.showKeyboard()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(session.terminal.bounds.size, stableSize)
        XCTAssertEqual(session.terminal.getTerminal().rows, stableRows)
        XCTAssertEqual(session.terminal.getTerminal().cols, stableCols)
        XCTAssertEqual(session.terminal.getTerminal().getBufferAsData(), stableOutput)
        XCTAssertTrue(session.terminal.isFirstResponder)
        let viewport = try XCTUnwrap(session.coordinator)
        XCTAssertLessThan(viewport.view.keyboardLayoutGuide.layoutFrame.minY, viewport.view.bounds.height,
                          "The test must show the software keyboard")
        if let palette = viewport.keyPalette, !palette.isHidden {
            XCTAssertLessThanOrEqual(palette.frame.maxY, viewport.view.keyboardLayoutGuide.layoutFrame.minY + 1,
                                     "Floating keys must stay above the software keyboard")
        }
        let cursorBottom = CGFloat(session.terminal.getTerminal().getCursorLocation().y + 1)
            * session.terminal.getOptimalFrameSize().height / CGFloat(session.terminal.getTerminal().rows)
        XCTAssertLessThanOrEqual(cursorBottom + session.terminal.transform.ty,
                                 viewport.view.keyboardLayoutGuide.layoutFrame.minY + 1)
        let keyboardImage = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        let keyboardAttachment = XCTAttachment(image: keyboardImage); keyboardAttachment.name = "Stable terminal above keyboard"; keyboardAttachment.lifetime = .keepAlways; add(keyboardAttachment)
        let hide = viewport.hideKeyboardButton
        XCTAssertNil(session.terminal.inputAccessoryView)
        XCTAssertFalse(hide.isHidden)
        XCTAssertEqual(hide.accessibilityLabel, "Hide keyboard")
        XCTAssertNotNil(hide.configuration?.image)
        XCTAssertEqual(hide.bounds.size, CGSize(width: 44, height: 44))
        XCTAssertEqual(hide.frame.maxY, viewport.view.keyboardLayoutGuide.layoutFrame.minY - 4, accuracy: 1)
        XCTAssertTrue(viewport.view.hitTest(hide.center, with: nil) === hide)
        if !viewport.keyPalette.isHidden {
            XCTAssertFalse(viewport.keyPalette.frame.intersects(hide.frame))
        }
        hide.sendActions(for: .primaryActionTriggered)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(hide.isHidden)
        XCTAssertFalse(session.terminal.isFirstResponder); XCTAssertFalse(session.keyboardVisible)
        XCTAssertEqual(session.terminal.bounds.size, stableSize)
        XCTAssertEqual(session.terminal.getTerminal().rows, stableRows)
        XCTAssertEqual(session.terminal.getTerminal().cols, stableCols)
        XCTAssertEqual(session.terminal.transform, .identity)
        XCTAssertEqual(store.selectedHostID, host.id); XCTAssertTrue(store.sessions[host.id] === session)
        XCTAssertTrue(String(decoding: session.terminal.getTerminal().getBufferAsData(), as: UTF8.self).contains("Read this output"))
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        let attachment = XCTAttachment(image: image); attachment.name = "Terminal with keyboard hidden"; attachment.lifetime = .keepAlways; add(attachment)
        session.showKeyboard()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(session.terminal.bounds.size, stableSize)
        XCTAssertEqual(session.terminal.getTerminal().rows, stableRows)
        XCTAssertEqual(session.terminal.getTerminal().cols, stableCols)
        XCTAssertEqual(session.terminal.getTerminal().getBufferAsData(), stableOutput)
        XCTAssertTrue(session.terminal.isFirstResponder)
        session.isLive = false
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertFalse(session.terminal.isFirstResponder)
        XCTAssertFalse(session.keyboardVisible)
        XCTAssertEqual(session.terminal.transform, .identity)
        XCTAssertEqual(session.terminal.getTerminal().getBufferAsData(), stableOutput)
        session.showKeyboard()
        XCTAssertFalse(session.terminal.isFirstResponder)
    }
    func testHostsSidebarDoesNotResizeTerminal() async throws {
        let store = AppStore(); store.configuration.onChange = nil
        var host = Host(name: "Production", address: "example.invalid", username: "fixture", keyID: "missing-fixture", tmuxSession: "codex")
        host.tmuxSelectionMade = true
        // Remove only the screenshot fixtures saved by earlier versions of this test.
        for record in store.configuration.state.hosts.values where record.deleted != true {
            let fixture = record.value
            if fixture.name == "Production", fixture.address == "example.invalid",
               fixture.keyID == "missing-fixture", fixture.tmuxSession == "codex" {
                try store.configuration.removeHost(fixture.id)
            }
        }
        let other = Host(name: "Development", address: "example.invalid", username: "fixture")
        store.hosts = [host, other]
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        let root = UIHostingController(rootView: HostListView().environmentObject(store).environment(\.scenePhase, .active))
        window.rootViewController = root; window.makeKeyAndVisible()
        defer { store.closeSession(host.id); window.isHidden = true; window.rootViewController = nil }
        try await Task.sleep(for: .milliseconds(300))
        store.selectHost(host.id)
        let session = try XCTUnwrap(store.sessions[host.id]); session.hasStarted = true; session.isLive = true
        try await Task.sleep(for: .milliseconds(1500))
        let logs = try store.openTab(from: session, name: "logs"); logs.hasStarted = true
        store.selectTab(session)
        session.hideKeyboard()
        try await Task.sleep(for: .milliseconds(500))
        func split(in controller: UIViewController) -> UISplitViewController? {
            if let value = controller as? UISplitViewController { return value }
            return controller.children.compactMap { split(in: $0) }.first
        }
        let navigation = try XCTUnwrap(split(in: root))
        XCTAssertFalse(navigation.isCollapsed, "Exercise the landscape sidebar")
        let terminalFrame = session.terminal.convert(session.terminal.bounds, to: window)
        XCTAssertLessThanOrEqual(terminalFrame.minY, window.safeAreaInsets.top + 1,
                                 "Terminal must start at the safe-area top without a toolbar")
        let size = session.terminal.bounds.size
        let rows = session.terminal.getTerminal().rows, cols = session.terminal.getTerminal().cols
        session.terminal.feed(text: "Sidebar keeps output and terminal dimensions\r\n$ ")
        let output = session.terminal.getTerminal().getBufferAsData()
        navigation.show(.primary)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(navigation.displayMode, .oneOverSecondary)
        XCTAssertEqual(session.terminal.bounds.size, size)
        XCTAssertEqual(session.terminal.getTerminal().rows, rows)
        XCTAssertEqual(session.terminal.getTerminal().cols, cols)
        XCTAssertEqual(session.terminal.getTerminal().getBufferAsData(), output)
        let screenshot = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        let attachment = XCTAttachment(image: screenshot); attachment.name = "Toolbar-free terminal and sidebar"; attachment.lifetime = .keepAlways; add(attachment)
        navigation.hide(.primary)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(session.terminal.bounds.size, size)
    }
    func testTerminalStaysDarkAcrossLegacyPreferencesAndSystemChanges() async throws {
        let store = AppStore()
        // This fixture applies preferences directly; live iCloud delivery must not replace them.
        store.configuration.onChange = nil
        let host = Host(name: "Appearance fixture", address: "example.invalid", username: "fixture", keyID: "missing-fixture")
        let session = store.session(for: host)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        let controller = TerminalCoordinator(session: session); session.coordinator = controller
        window.rootViewController = controller; window.makeKeyAndVisible()
        defer { store.closeSession(host.id); window.isHidden = true; window.rootViewController = nil }
        try await Task.sleep(for: .milliseconds(200))
        window.layoutIfNeeded()
        session.terminal.feed(text: "Appearance keeps terminal output\r\n$ ")
        func output() -> String {
            String(decoding: session.terminal.getTerminal().getBufferAsData(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let before = output()
        var value = TerminalPreferences()
        for appearance in [AppAppearance.dark, .light, .system] {
            value.appearance = appearance; session.applyPreferences(value)
            let traits = UITraitCollection(userInterfaceStyle: .dark)
            for _ in 0..<20 {
                if session.terminal.nativeBackgroundColor == UIColor.systemBackground.resolvedColor(with: traits) { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            XCTAssertEqual(session.terminal.nativeBackgroundColor, UIColor.systemBackground.resolvedColor(with: traits))
            XCTAssertEqual(session.terminal.nativeForegroundColor, UIColor.label.resolvedColor(with: traits))
            XCTAssertEqual(session.terminal.keyboardAppearance, .dark)
            XCTAssertEqual(controller.keyPalette.traitCollection.userInterfaceStyle, .dark)
            XCTAssertEqual(store.colorScheme, .dark)
            XCTAssertEqual(output(), before)
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
            let attachment = XCTAttachment(image: image); attachment.name = "Dark terminal with legacy " + appearance.title + " preference"; attachment.lifetime = .keepAlways; add(attachment)
        }
        value.appearance = .system; session.applyPreferences(value)
        for style in [UIUserInterfaceStyle.dark, .light] {
            window.overrideUserInterfaceStyle = style
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertEqual(session.terminal.nativeBackgroundColor, UIColor.systemBackground.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)))
        }
        XCTAssertEqual(output(), before)
    }
    func testDisconnectRemovesTerminalFromVisibleHierarchy() async throws {
        let store = AppStore()
        let host = Host(name: "UI fixture", address: "example.invalid", username: "fixture", keyID: "missing-" + UUID().uuidString)
        store.hosts = [host]
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        let controller = UIHostingController(rootView: HostListView().environmentObject(store).environment(\.scenePhase, .active))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        let initialOrientation = scene.effectiveGeometry.interfaceOrientation
        defer { window.isHidden = true; window.rootViewController = nil }
        try await Task.sleep(for: .milliseconds(200))
        store.selectHost(host.id)
        let session = try XCTUnwrap(store.sessions[host.id])
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertNotNil(session.terminal.window)
        session.isLive = true; session.status = "Connected"
        session.terminal.feed(text: "Welcome to the terminal\r\n$ ")
        for _ in 0..<50 {
            if scene.traitCollection.userInterfaceIdiom != .phone || scene.effectiveGeometry.interfaceOrientation.isLandscape { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        if scene.traitCollection.userInterfaceIdiom == .phone {
            XCTAssertEqual(scene.effectiveGeometry.interfaceOrientation, .landscapeRight, "The iPhone terminal must remain in its fixed orientation")
        } else {
            XCTAssertEqual(scene.effectiveGeometry.interfaceOrientation, initialOrientation, "iPad orientation must remain under user control")
        }
        try await Task.sleep(for: .milliseconds(600))
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "Connected terminal layout"; attachment.lifetime = .keepAlways
        add(attachment)
        store.closeSession(host.id)
        for _ in 0..<50 {
            if session.terminal.window == nil && scene.effectiveGeometry.interfaceOrientation == initialOrientation { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(scene.effectiveGeometry.interfaceOrientation, initialOrientation)
        XCTAssertNil(store.selectedHostID)
        XCTAssertNil(session.terminal.window, "Disconnect must remove the terminal from the displayed hierarchy")
        XCTAssertNil(session.coordinator)
        XCTAssertTrue(store.sessions.isEmpty, "Rendering the empty detail must not recreate a session")
    }
    func testExplicitDisconnectClearsSelectionAndNeedsNewUserSelection() {
        let store = AppStore()
        let host = Host(name: "Disconnect fixture", address: "example.invalid", username: "fixture", keyID: "missing-fixture")
        store.hosts = [host]
        store.selectHost(host.id)
        let session = store.sessions[host.id]!
        session.isLive = true
        session.error = "Old error"
        session.pendingFingerprint = "Old fingerprint"
        session.changedFingerprint = true
        session.showingPassphrase = true
        session.passphrase = "synthetic"
        session.terminal.controlModifier = true
        session.terminal.metaModifier = true
        session.terminal.feed(text: "Old output")
        store.closeSession(host.id)
        XCTAssertNil(store.selectedHostID)
        XCTAssertNil(store.sessions[host.id])
        XCTAssertFalse(session.isLive)
        XCTAssertFalse(session.isConnecting)
        XCTAssertNil(session.error)
        XCTAssertNil(session.pendingFingerprint)
        XCTAssertFalse(session.showingPassphrase)
        XCTAssertTrue(session.passphrase.isEmpty)
        XCTAssertFalse(session.terminal.controlModifier)
        XCTAssertFalse(session.terminal.metaModifier)
        XCTAssertTrue(session.hasStarted, "A pending view task must not start this closed session")
        session.resume()
        XCTAssertFalse(session.isConnecting)
        store.selectHost(host.id)
        XCTAssertFalse(store.sessions[host.id] === session)
        XCTAssertFalse(store.sessions[host.id]!.hasStarted)
        store.closeSession(host.id)
    }
    func testClosingAnotherSessionPreservesCurrentSelection() {
        let store = AppStore()
        let first = Host(name: "First", address: "example.invalid", username: "fixture", keyID: "missing-fixture")
        let second = Host(name: "Second", address: "example.invalid", username: "fixture", keyID: "missing-fixture")
        store.hosts = [first, second]
        store.selectHost(first.id)
        store.selectHost(second.id)
        store.closeSession(first.id)
        XCTAssertEqual(store.selectedHostID, second.id)
        XCTAssertNotNil(store.sessions[second.id])
        store.closeSession(second.id)
    }
    func testCancellingSessionPickerClosesTheLocalSession() async throws {
        let store = AppStore()
        let host = Host(name: "Picker fixture", address: "example.invalid", username: "fixture", keyID: "missing-fixture")
        store.hosts = [host]; store.selectHost(host.id)
        let session = try XCTUnwrap(store.sessions[host.id])
        let waiting = Task { try await session.requestTmuxSelection() }
        await Task.yield()
        XCTAssertTrue(session.selectingTmux)
        session.cancelTmuxSelection()
        do { _ = try await waiting.value; XCTFail("The waiting connection must be cancelled") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertFalse(session.selectingTmux); XCTAssertNil(store.selectedHostID)
        XCTAssertNil(store.sessions[host.id])
    }
    func testSessionPickerValidatesBeforeResuming() async throws {
        let store = AppStore()
        let host = Host(name: "Picker fixture", address: "example.invalid", username: "fixture", keyID: "missing-fixture")
        let session = store.session(for: host)
        let waiting = Task { try await session.requestTmuxSelection() }
        await Task.yield()
        session.selectTmuxSession("invalid;name")
        XCTAssertTrue(session.selectingTmux); XCTAssertNotNil(session.tmuxSelectionError)
        session.selectTmuxSession("work")
        let selected = try await waiting.value
        XCTAssertEqual(selected.name, "work"); XCTAssertFalse(selected.create)
        XCTAssertFalse(session.selectingTmux)
        store.closeSession(host.id)
    }
    func testChineseCompositionSendsOnlyCommittedText() {
        let terminal = SafeTerminalView(frame: CGRect(x: 0, y: 0, width: 393, height: 500))
        let output = InputRecorder(); terminal.terminalDelegate = output
        terminal.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0))
        XCTAssertTrue(output.data.isEmpty, "Pinyin composition must not reach the server")
        terminal.insertText("你")
        XCTAssertEqual(String(decoding: output.data, as: UTF8.self), "你")
    }
    func testCompositionPreviewTracksEditingCommitAndCancellation() async throws {
        let store = AppStore(); store.configuration.onChange = nil
        let host = Host(name: "Pinyin fixture", address: "example.invalid", username: "fixture", keyID: "missing-fixture")
        let session = store.session(for: host); session.hasStarted = true; session.isLive = true
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        let controller = TerminalCoordinator(session: session); session.coordinator = controller
        window.rootViewController = controller; window.makeKeyAndVisible()
        defer { store.closeSession(host.id); window.isHidden = true; window.rootViewController = nil }
        try await Task.sleep(for: .milliseconds(300))
        let terminal = try XCTUnwrap(session.terminal as? SafeTerminalView)
        let output = InputRecorder(); terminal.terminalDelegate = output
        session.showKeyboard()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(terminal.isFirstResponder)
        let rows = terminal.getTerminal().rows, cols = terminal.getTerminal().cols
        terminal.feed(text: "\u{1b}[999;999H")
        let buffer = terminal.getTerminal().getBufferAsData()
        terminal.setMarkedText("nihao", selectedRange: NSRange(location: 5, length: 0))
        XCTAssertEqual(controller.compositionPreview.text, "nihao")
        XCTAssertFalse(controller.compositionPreview.isHidden)
        XCTAssertTrue(output.data.isEmpty)
        XCTAssertEqual(terminal.getTerminal().getBufferAsData(), buffer)
        XCTAssertLessThanOrEqual(controller.compositionPreview.frame.maxX, controller.view.bounds.width)
        XCTAssertLessThanOrEqual(controller.compositionPreview.frame.maxY, controller.view.keyboardLayoutGuide.layoutFrame.minY + 1)
        terminal.deleteBackward()
        XCTAssertEqual(controller.compositionPreview.text, "niha")
        XCTAssertTrue(output.data.isEmpty)
        terminal.setMarkedText("ni'hao", selectedRange: NSRange(location: 6, length: 0))
        try await Task.sleep(for: .milliseconds(150))
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        let attachment = XCTAttachment(image: image); attachment.name = "Visible Pinyin composition"; attachment.lifetime = .keepAlways; add(attachment)
        terminal.insertText("你好")
        XCTAssertEqual(output.data, Data("你好".utf8))
        XCTAssertTrue(controller.compositionPreview.isHidden)
        terminal.setMarkedText("cancel", selectedRange: NSRange(location: 6, length: 0))
        terminal.setMarkedText(nil, selectedRange: NSRange(location: 0, length: 0))
        XCTAssertTrue(controller.compositionPreview.isHidden)
        XCTAssertEqual(output.data, Data("你好".utf8))
        terminal.setMarkedText("unfinished", selectedRange: NSRange(location: 10, length: 0))
        session.hideKeyboard()
        XCTAssertTrue(controller.compositionPreview.isHidden)
        XCTAssertNil(terminal.compositionText)
        XCTAssertEqual(output.data, Data("你好".utf8))
        XCTAssertEqual(terminal.getTerminal().rows, rows)
        XCTAssertEqual(terminal.getTerminal().cols, cols)
        XCTAssertEqual(terminal.getTerminal().getBufferAsData(), buffer)
    }
    func testMarkedTextDeletionStaysLocalAndPreservesUnicode() {
        let terminal = SafeTerminalView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        let output = InputRecorder(); terminal.terminalDelegate = output
        terminal.setMarkedText("nihao", selectedRange: NSRange(location: 2, length: 2))
        terminal.deleteBackward()
        XCTAssertEqual(terminal.compositionText, "nio")
        terminal.setMarkedText("ni😊", selectedRange: NSRange(location: 4, length: 0))
        terminal.deleteBackward()
        XCTAssertEqual(terminal.compositionText, "ni")
        terminal.setMarkedText("ni", selectedRange: NSRange(location: 0, length: 0))
        terminal.deleteBackward()
        XCTAssertEqual(terminal.compositionText, "ni")
        terminal.setMarkedText("n", selectedRange: NSRange(location: 1, length: 0))
        terminal.deleteBackward()
        XCTAssertNil(terminal.compositionText)
        XCTAssertTrue(output.data.isEmpty)
    }
    func testCompositionObserverForwardsNativeInputDelegateCallbacks() {
        let terminal = SafeTerminalView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        let native = TextInputDelegateRecorder()
        terminal.inputDelegate = native
        terminal.observeComposition()
        var observed: String?
        terminal.compositionChanged = { observed = terminal.compositionText }
        terminal.setMarkedText("pin", selectedRange: NSRange(location: 3, length: 0))
        XCTAssertEqual(observed, "pin")
        XCTAssertEqual(native.calls, ["selectionWillChange", "textWillChange", "textDidChange", "selectionDidChange"])
        let output = InputRecorder(); terminal.terminalDelegate = output
        terminal.unmarkText()
        XCTAssertNil(observed)
        XCTAssertEqual(output.data, Data("pin".utf8), "An explicit unmark commits exactly once")
    }
    func testControlModifierIsOneShot() {
        let terminal = SafeTerminalView(frame: CGRect(x: 0, y: 0, width: 393, height: 500))
        let output = InputRecorder(); terminal.terminalDelegate = output
        // The app removes SwiftTerm's default keyboard accessory.
        terminal.inputAccessoryView = nil
        terminal.controlModifier = true; terminal.insertText("c"); terminal.insertText("x")
        XCTAssertEqual(output.data, Data([3, 120]))
        XCTAssertFalse(terminal.controlModifier)
    }
    func testKeychainWorksInsideSignedSimulatorApp() throws {
        let vault = KeychainStore(service: "me.tianyong.term-anywhere.ios-tests." + UUID().uuidString)
        defer { try? vault.delete(account: "key:fixture") }
        try vault.save(Data("synthetic-test-only".utf8), account: "key:fixture")
        XCTAssertEqual(try vault.read(account: "key:fixture"), Data("synthetic-test-only".utf8))
    }
    func testApplicationCursorAndTerminalSize() {
        let terminal = SafeTerminalView(frame: CGRect(x: 0, y: 0, width: 393, height: 500))
        terminal.feed(text: "\u{1b}[?1h")
        XCTAssertTrue(terminal.getTerminal().applicationCursor)
        terminal.feed(text: "\u{1b}[?1l")
        XCTAssertFalse(terminal.getTerminal().applicationCursor)
        XCTAssertGreaterThan(terminal.getTerminal().cols, 20)
    }
}
@MainActor private final class InputRecorder: @preconcurrency TerminalViewDelegate {
    var data = Data()
    func send(source: TerminalView, data: ArraySlice<UInt8>) { self.data.append(contentsOf: data) }
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
    func bell(source: TerminalView) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

@MainActor private final class TextInputDelegateRecorder: NSObject, UITextInputDelegate {
    var calls: [String] = []
    func conversationContext(_ context: UIConversationContext?, didChange textInput: UITextInput?) { calls.append("conversationContext") }
    func selectionWillChange(_ textInput: UITextInput?) { calls.append("selectionWillChange") }
    func selectionDidChange(_ textInput: UITextInput?) { calls.append("selectionDidChange") }
    func textWillChange(_ textInput: UITextInput?) { calls.append("textWillChange") }
    func textDidChange(_ textInput: UITextInput?) { calls.append("textDidChange") }
}
