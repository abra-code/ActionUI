// ActionUIWinUI/Apps/PreviewSupport/Preview.swift - the preview tool: renders ActionUI JSON with
// the WinUI renderer into a PNG of the window's whole content area (below the title bar), in a
// window of the given content size (or, without one, the size the content asks for, as an
// application's window opens; larger in either case when the content needs more), and prints where
// WinUI placed each element (its frame in its parent), so a run can be compared with SwiftUI's and
// GTK's.
//
// Usage: ActionUIWinUIPreview UI.json PNG_PATH [WIDTH HEIGHT] [options]
//   Relative image paths in the JSON are taken from the JSON file's folder.
//   --invoke ID              after the first layout, operates element ID as an accessibility tool
//                            does (UI Automation's Invoke: a Button is pressed); repeatable, in order
//   --toggle ID              the same with UI Automation's Toggle (a Toggle turns over), or its
//                            ExpandCollapse (a DisclosureGroup, a Picker's menu opens or closes)
//   --invoke-row ID ROW      the same with the element List ID shows in row ROW (from 0; a Button cell)
//   --invoke-part ID N       the same with the Nth part (from 0) of element ID that can be invoked (a
//                            Stepper's minus is 0, its plus 1; a Text's Nth link in its markdown)
//   --expect-part ID N NAME  fails unless element ID has an Nth part, counted as for --invoke-part, and an
//                            accessibility tool reads NAME for it; the part is not invoked
//   --select-part ID N       the same with UI Automation's SelectionItem and the Nth part (from 0) of
//                            element ID that can be selected (a TabView's tab, a List's row)
//   --set-text ID TEXT       the same with UI Automation's SetValue (a TextField's text, as typed; a
//                            Slider's position, TEXT read as a number; a ColorPicker's color, TEXT
//                            "#RRGGBB" or "#RRGGBBAA", as picked in its flyout)
//   --scroll ID X Y          scrolls ScrollView ID to the offset (X, Y), without animation
//   --scroll-row ID ROW      scrolls List ID so that row ROW (from 0) is in view
//   --expect-row-name ID ROW NAME  fails unless accessibility tools name List ID's row ROW (from 0) NAME
//   --drag ID X1 Y1 X2 Y2    drags with the real mouse from (X1, Y1) to (X2, Y2) in element ID's
//                            coordinates, as a user does (it moves the pointer of whoever runs it)
//   --hover ID X Y           moves the real mouse to (X, Y) in element ID's coordinates and leaves it there, as a user
//                            does; a tooltip opens a while later (--delay)
//   --wheel ID X Y DX DY     turns the real mouse wheel over (X, Y) in element ID's coordinates, DY
//                            notches toward the bottom (a wheel turned toward the user) and the tilt
//                            wheel DX notches toward the right, as a user does (it moves the pointer)
//   --mouse-back ID X Y      clicks the real mouse's back button at (X, Y) in element ID's coordinates, as
//                            a user does (it moves the pointer)
//   --key ID KEY MODIFIERS   types KEY (a Windows virtual key, 37 Left) on the real keyboard holding
//                            MODIFIERS (Control 1, Alt 2, Shift 4), the window of element ID in front
//   --expect-width ID W      fails unless element ID (its frame in its parent) is W wide, within half a
//                            point (a split view's pane after a drag)
//   --expect-height ID H     the same for its height (a Diff's rows)
//   --expect-content-frame ID Y H  the top and the height of the element's own object inside its box (from the
//                            top of its frame, padding included), not of the box: a control in a smaller
//                            frame keeps its height and is centered (Y negative when it overflows)
//   --expect-layout ID W H NAME  gives AdaptiveView ID a frame of W x H and has WinUI lay the window out,
//                            then fails unless the layout named NAME is already shown and laid out in it: no
//                            frame is drawn in between, so none can show another layout
//   --invoke-menu-item ID N  the same as --invoke with the Nth item (from 0) of Menu ID's menu (separators
//                            and headers count), as a click on it does
//   --toggle-menu-item ID N  the same with UI Automation's Toggle (a Toggle's check item turns over)
//   --add-row ID TEXT        appends a row to element ID's content through the model, as an adapter
//                            does (a List's rows), its columns TEXT split at "|"; repeatable, in order.
//                            An operation on an element after rows or properties changed waits for
//                            the change to reach the screen (a template row's controls are made then)
//   --add-rows ID N TEXT     appends N rows at once, as --add-row, each TEXT with "#" replaced by the
//                            row's number from 1 (a long lazy stack)
//   --set-value ID VALUE     sets element ID's value through the model, as an adapter does (VALUE a
//                            number when it reads as one, else a string)
//   --set-property ID NAME VALUE  sets element ID's property NAME through the model, as an adapter
//                            does (VALUE a Bool when it is "true" or "false", an Int when it reads as a
//                            whole number, else a number when it reads as one, else a string)
//   --set-path ID IDS        sets NavigationStack ID's navigationPath state through the model, as an
//                            adapter does (IDS the destination ids, comma separated; "-" for none)
//   --set-state ID KEY VALUE sets element ID's state KEY through the model, as an adapter does
//                            (VALUE "true" or "false" a Bool, a number a Double, else the text):
//                            sheetVisible false closes a sheet
//   --expect-state ID KEY VALUE  fails unless element ID's state KEY reads VALUE (as text: "true",
//                            "0.5", a string) at that point (a WebView's title after a --delay)
//   --expect-brush ID PART COLOR  fails unless element ID paints PART ("foreground", "background",
//                            "fill" or "stroke") with COLOR, "#RRGGBB" (or "#RRGGBBAA" when not opaque),
//                            at that point (a named color after a --theme switch)
//   --expect-automation ID FIELD TEXT  fails unless an accessibility tool reads TEXT as element ID's
//                            FIELD ("name", "help", "id" or "accelerator", its keyboard shortcut),
//                            through its UI Automation peer
//   --expect-tooltip ID TEXT  fails unless one tooltip is open in the window or popup element ID is in and says
//                            TEXT ("-": none is open)
//   --delay MS               waits MS milliseconds before the next operation (or the rendering): a
//                            LoadableView's remote description loading
//   --wait-for-state ID KEY VALUE MS  waits until element ID's state KEY reads VALUE (as --expect-state),
//                            checking every 100 ms, then goes on; fails when it does not within MS
//                            milliseconds. Use it where the time varies, such as a WebView's title
//                            after the browser's first start
//   --wait-for-log TEXT MS   the same until a message ActionUI logged contains TEXT (as --expect-log)
//   --wait-for-action ACTION MS  the same until the action ACTION has fired (as --expect-action)
//   --wait                   lets the changes the operations before it made reach the screen before
//                            the next operation on screen (a screen pushed by an invoke, then its
//                            back button)
//   --theme THEME            shows the window's content in THEME from then on: "dark", "light" or
//                            "default" (the app's), as the system's mode switched while running
//   --max-instances ID N     fails when element ID holds more than N template instances when the
//                            window is rendered (a lazy stack made rows out of view)
//   --expect-action ACTION   fails unless the action ACTION fired; repeatable
//   --forbid-action ACTION   fails if the action ACTION fired (a renderer's own change taken for the
//                            user's); repeatable. Actions after the rendering, as the window closes,
//                            count for neither
//   --expect-log TEXT        fails unless a message ActionUI logged contains TEXT (a VideoPlayer's
//                            video opened); repeatable
//   --forbid-log TEXT        fails if a message ActionUI logged contains TEXT (an add-on element's
//                            placeholder); repeatable
//   --on-action ACTION ID TEXT  when ACTION fires, sets element ID's value to TEXT (a Text shows it)
//   --fetch-limit BYTES      a LoadableView's download is refused past BYTES (default: 16 MB)
//   --configuration JSON     the host's configuration (ActionUIConfiguration), before the JSON loads
//   --refuse-remote-loads    a host trust policy that refuses LoadableViews' remote loads
//   --allow-user-scripts     a host trust policy that lets any content's WebViews run their user scripts
//   --refuse-media           a host trust policy that refuses every VideoPlayer address but a local file
//                            (of the trust policy options, the last one given wins)
//   --refuse-file-links      a host trust policy that lets no content open a local file as a link
//   --save-downloads FOLDER WHEN  a host's download handler: each file a WebView's page offers is saved in
//                            FOLDER under the name suggested for it, WHEN milliseconds after the question (0: before
//                            the handler returns), or, WHEN "closed", once the window has closed. Each question, answer and
//                            end is logged ("preview: download ...")
//   --cancel-downloads       the same, and each file is refused
//   --after-closing MS       the program goes on for MS milliseconds once its window has closed
//   --no-launch              a Link the trust policy lets open logs its address and opens nothing (no
//                            browser or other app starts)
//   --windowed-popovers      popovers in windows of their own, as in an application (else kept inside the
//                            window's content, so the rendering includes them; this rendering does not)
//   --close-key LETTER       Ctrl+LETTER closes the window as its close button does (actionui-mcp's Ctrl+W);
//                            the window stays open and each request is logged ("the window was asked to
//                            close (N)"), so --expect-log and --forbid-log count them
// Every action that fires is printed. Prints "preview:" lines; exit status 0 when the JSON
// loaded and rendered, the PNG is not empty, every operation worked, every expected action fired
// at least once, every expected log message was logged and no element held more template instances
// than --max-instances allows. Built and run by Scripts/ci-windows.py winui.
//
// Two programs run it (runActionUIWinUIPreview): ActionUIWinUIPreview (Apps/Preview), with the add-on probe, and
// ActionUIWinUIAddOnPreview (ActionUIWinUI/Library), with the add-ons ActionUI.dll links. A library in ActionUI's
// package, so the tool reaches the renderer's own types; the add-ons depend on ActionUI, so only a program in
// another package can link them.

import ActionUI
import CWinUI
import Dispatch
import ucrt
import Synchronization

@MainActor
final class Preview {
    static let shared = Preview()

    var jsonPath = ""
    var pngPath = ""
    /// The content size asked for; nil: the content's own (as an application's window opens).
    var contentSize: ActionUIWinUISize?
    var window: WinUIObject?
    /// The letter of --close-key; nil: none.
    var closeKey: Character?
    /// How often the window was asked to close (--close-key).
    var closeRequests = 0
    var tree: WinUIWindow?
    var rendered = false
    /// The --invoke, --toggle, --set-text, --scroll and --set-property operations, in order.
    var invocations: [Operation] = []

    enum Operation {
        case invoke(Int), invokeRow(Int, Int), invokePart(Int, Int), expectNoPart(Int, Int), expectPart(Int, Int, String), selectPart(Int, Int), toggle(Int), setText(Int, String), scroll(Int, Double, Double), scrollRow(Int, Int), expectRowName(Int, Int, String), invokeMenuItem(Int, Int), toggleMenuItem(Int, Int),
             drag(Int, Double, Double, Double, Double), hover(Int, Double, Double), expectToolTip(Int, String), wheel(Int, Double, Double, Double, Double), mouseBack(Int, Double, Double), key(Int, Int32, UInt32), expectWidth(Int, Double), expectHeight(Int, Double), expectContentFrame(Int, Double, Double), expectLayout(Int, Int, Int, String), delay(Int), expectState(Int, String, String), expectBrush(Int, ActionUIWinUIBrushProperty, String), expectAutomation(Int, String, String),
             setProperty(Int, String, String), setValue(Int, String), addRow(Int, String), addRows(Int, Int, String), setPath(Int, [Int]), setState(Int, String, String), wait, theme(ActionUIWinUITheme),
             waitForState(Int, String, String, Int), waitForLog(String, Int), waitForAction(String, Int)

        var viewID: Int {
            switch self {
            case .invoke(let id), .invokeRow(let id, _), .invokePart(let id, _), .expectNoPart(let id, _), .expectPart(let id, _, _), .selectPart(let id, _), .toggle(let id), .setText(let id, _), .scroll(let id, _, _), .scrollRow(let id, _), .expectRowName(let id, _, _), .invokeMenuItem(let id, _), .toggleMenuItem(let id, _), .setProperty(let id, _, _), .setValue(let id, _),
                 .drag(let id, _, _, _, _), .hover(let id, _, _), .expectToolTip(let id, _), .wheel(let id, _, _, _, _), .mouseBack(let id, _, _), .key(let id, _, _), .expectWidth(let id, _), .expectHeight(let id, _), .expectContentFrame(let id, _, _), .expectLayout(let id, _, _, _), .expectState(let id, _, _), .expectBrush(let id, _, _), .expectAutomation(let id, _, _),
                 .addRow(let id, _), .addRows(let id, _, _), .setPath(let id, _), .setState(let id, _, _), .waitForState(let id, _, _, _):
                return id
            case .wait, .delay, .theme, .waitForLog, .waitForAction:
                return 0
            }
        }

        /// The most milliseconds it waits for its condition (--wait-for-state, --wait-for-log,
        /// --wait-for-action); nil for any other operation.
        var waitLimit: Int? {
            switch self {
            case .waitForState(_, _, _, let milliseconds), .waitForLog(_, let milliseconds), .waitForAction(_, let milliseconds):
                return milliseconds
            default:
                return nil
            }
        }

        /// Whether what it changes reaches the screen later (the model's changes after a sync, a drag's
        /// input as the UI thread takes it), so an operation on screen after it waits.
        var showsLater: Bool {
            switch self {
            case .setProperty, .setValue, .addRow, .addRows, .setPath, .setState, .wait, .drag, .hover, .wheel, .mouseBack, .key, .delay, .theme,
                 .waitForState, .waitForLog, .waitForAction: true
            case .invoke, .invokeRow, .invokePart, .expectNoPart, .expectPart, .selectPart, .toggle, .setText, .scroll, .scrollRow, .expectRowName, .invokeMenuItem, .toggleMenuItem, .expectWidth, .expectHeight, .expectContentFrame, .expectLayout, .expectState, .expectBrush, .expectAutomation, .expectToolTip: false
            }
        }

        /// Whether it operates an element on screen, so it waits for an earlier change to be shown. A
        /// drag does both: it reads where the element is now, and its input reaches the screen later.
        var operatesOnScreen: Bool {
            switch self {
            case .drag, .hover, .wheel, .mouseBack, .key:
                return true
            default:
                break
            }
            return !showsLater
        }
    }
    var expectedActions: [String] = []
    var forbiddenActions: [String] = []
    var valuesOnAction: [String: (viewID: Int, text: String)] = [:]
    var firedActions: [String] = []
    /// False once an --invoke found no element or the shim refused it.
    var invocationsWorked = true
    /// The position (in invocations) of the drag whose pointer was moved to its start (runOperations).
    var dragApproached: Int?
    /// --max-instances: element id to the most template instances it may hold.
    var maxInstances: [Int: Int] = [:]
    /// False once an element held more template instances than --max-instances allows.
    var instancesWithinLimit = true
    /// --save-downloads, --cancel-downloads: the host's download handler, which ActionUI keeps too.
    var downloads: DownloadHandler?
    /// --after-closing.
    var millisecondsAfterClosing = 0
    /// ActionUI's logger while it keeps the messages (--expect-log, --forbid-log, --wait-for-log); nil: not kept.
    var recordingLogger: RecordingLogger?

    func say(_ line: String) {
        print("preview: \(line)")
    }

    func launched() {
        guard MainLoopBridge.install() else {
            say("the main queue bridge could not be installed")
            finish()
            return
        }
        guard let json = readFile(jsonPath) else {
            say("cannot read \(jsonPath)")
            finish()
            return
        }
        // Relative image paths in the JSON are taken from its folder (the PNG path was made
        // absolute before).
        if let folder = jsonFolder(jsonPath) {
            let changed = folder.withCString(encodedAs: UTF16.self) { _wchdir($0) }
            if changed != 0 {
                say("cannot change to the JSON file's folder \(folder)")
            }
        }
        do {
            let tree = try WinUIWindow.load(json: json, windowUUID: "preview")
            self.tree = tree
            // No view: no element loaded, no view model for the root, or its WinUI object could not
            // be made (the log says which).
            guard let content = tree.view else {
                say("the ActionUI JSON has no root element to show")
                finish()
                return
            }
            guard let window = WinUIObject(adopting: actionUIWinUIWindowCreate()) else {
                say(WinUIError.last("creating the window").description)
                finish()
                return
            }
            self.window = window
            guard actionUIWinUIWindowSetTitle(window.pointer, "ActionUI WinUI preview"),
                  case let firstSize = contentSize ?? tree.openingSize(),
                  actionUIWinUIWindowSetContentSize(window.pointer, firstSize.width, firstSize.height),
                  actionUIWinUIWindowSetContent(window.pointer, content.pointer) else {
                say(WinUIError.last("setting up the window").description)
                finish()
                return
            }
            if let closeKey, let scalar = closeKey.unicodeScalars.first {
                guard actionUIWinUIWindowSetCloseKey(window.pointer, Int32(scalar.value), 1),
                      actionUIWinUIWindowOnClosing(window.pointer, { _ in
                          MainActor.assumeIsolated {
                              Preview.shared.closeRequests += 1
                              // Through ActionUI's logger, which --expect-log and --forbid-log read.
                              ActionUIModel.shared.logger.log("the window was asked to close (\(Preview.shared.closeRequests))", .info)
                          }
                          return false
                      }, nil, nil) else {
                    say(WinUIError.last("giving the window Ctrl+\(closeKey)").description)
                    finish()
                    return
                }
            }
            // At the size asked for, or larger when the content needs more, once it has loaded (as a
            // window of WinUIApplication): the rendering then shows all of it, at a size that tells.
            tree.fit(window, wanted: contentSize.map { (Int($0.width.rounded()), Int($0.height.rounded())) }, cloaks: false)
            guard actionUIWinUIWindowActivate(window.pointer) else {
                say(WinUIError.last("showing the window").description)
                finish()
                return
            }
        } catch {
            say("the ActionUI JSON did not load: \(error)")
            finish()
            return
        }
        ActionUIModel.shared.setDefaultActionHandler { actionID, windowUUID, viewID, _, context in
            let shownContext = context.map { "\($0)" }
            MainActor.assumeIsolated {
                Preview.shared.actionFired(actionID, windowUUID: windowUUID, viewID: viewID, context: shownContext)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(800)) {
            MainActor.assumeIsolated { Preview.shared.invokeThenRender() }
        }
    }

    func actionFired(_ actionID: String, windowUUID: String, viewID: Int, context: String?) {
        // After the rendering the window closes: what fires then (an onDisappear) is the closing's,
        // printed but not counted for --expect-action and --forbid-action.
        guard !rendered else {
            say("action \(actionID) from element \(viewID) as the window closes (not counted)")
            return
        }
        firedActions.append(actionID)
        say("action \(actionID) from element \(viewID)" + (context.map { " with context \($0)" } ?? ""))
        if let change = valuesOnAction[actionID] {
            ActionUIModel.shared.setElementValue(windowUUID: windowUUID, viewID: change.viewID, value: change.text)
        }
    }

    /// Operates the elements named by --invoke, then lets the model's changes reach WinUI (a sync,
    /// then a layout) before reporting and rendering.
    func invokeThenRender() {
        guard !invocations.isEmpty else {
            reportAndRender()
            return
        }
        runOperations(from: 0)
    }

    /// Runs the operations from `start` on, in order. One that operates an element on screen after
    /// one whose change reaches the screen later waits for it to be shown first.
    func runOperations(from start: Int) {
        for position in start..<invocations.count {
            let operation = invocations[position]
            if position > start, operation.operatesOnScreen, invocations[position - 1].showsLater {
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(300)) {
                    MainActor.assumeIsolated { Preview.shared.runOperations(from: position) }
                }
                return
            }
            if case .wait = operation {
                say("waiting for the changes to be shown")
                continue
            }
            if case .theme(let theme) = operation {
                guard let window, actionUIWinUIWindowSetTheme(window.pointer, theme) else {
                    say(WinUIError.last("setting the window's theme").description)
                    invocationsWorked = false
                    continue
                }
                say("set the window's theme to \(theme == ActionUIWinUIThemeDark ? "dark" : theme == ActionUIWinUIThemeLight ? "light" : "the app's")")
                continue
            }
            if case .delay(let milliseconds) = operation {
                say("waiting \(milliseconds) ms")
                let next = position + 1
                // Last: the rendering after the usual settling time too.
                let settle = next < invocations.count ? 0 : 500
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(milliseconds + settle)) {
                    MainActor.assumeIsolated {
                        if next < Preview.shared.invocations.count {
                            Preview.shared.runOperations(from: next)
                        } else {
                            Preview.shared.reportAndRender()
                        }
                    }
                }
                return
            }
            if let limit = operation.waitLimit {
                say("waiting up to \(limit) ms for \(waitedFor(operation))")
                let started = DispatchTime.now()
                waitForCondition(at: position, started: started, deadline: started + .milliseconds(limit))
                return
            }
            let viewID = operation.viewID
            guard let node = tree?.root.flatMap({ find(viewID, in: $0) }), let view = node.view else {
                say("element \(viewID): no such element on screen")
                invocationsWorked = false
                continue
            }
            // A drag starts where the pointer already rests, as a hand's does: the pointer is moved there and
            // the window takes that move (the event loop runs) before the drag is pressed. Sent together, the
            // move and the press sometimes did not reach a Map just shown under a pointer left elsewhere.
            if case .drag(_, let fromX, let fromY, _, _) = operation, dragApproached != position {
                dragApproached = position
                if let window, actionUIWinUIWindowSendPointerMove(window.pointer, view.pointer, fromX, fromY) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(100)) {
                        MainActor.assumeIsolated { Preview.shared.runOperations(from: position) }
                    }
                    return
                }
                // Not moved: logged, and the drag below runs anyway (it brings the window forward the same way).
                say("element \(viewID): \(WinUIError.last("moving the pointer to the drag's start"))")
            }
            let worked: Bool
            let what: String
            switch operation {
            case .invoke:
                worked = actionUIWinUIAutomationInvoke(view.pointer)
                what = "invoked"
            case .invokeRow(_, let row):
                if let element = WinUIObject(adopting: actionUIWinUIListCopyItemElement(view.pointer, Int32(row))) {
                    worked = actionUIWinUIAutomationInvoke(element.pointer)
                } else {
                    worked = false
                }
                what = "invoked row \(row) of"
            case .invokePart(_, let part):
                worked = actionUIWinUIAutomationInvokePart(view.pointer, Int32(part))
                what = "invoked part \(part) of"
            case .expectNoPart(_, let part):
                // By its name, so that a part which should not be there is not invoked.
                let copy = actionUIWinUIAutomationCopyPartName(view.pointer, Int32(part))
                actionUIWinUIFreeString(copy)
                guard copy == nil,
                      "\(WinUIError.last("reading its parts"))".contains("no such part") else {
                    say("element \(viewID): it has a part \(part), or its parts could not be read")
                    invocationsWorked = false
                    continue
                }
                worked = true
                what = "found no part \(part) in"
            case .expectPart(_, let part, let expected):
                guard let copy = actionUIWinUIAutomationCopyPartName(view.pointer, Int32(part)) else {
                    worked = false
                    what = "reading the name of part \(part) of"
                    break
                }
                let name = String(cString: copy)
                actionUIWinUIFreeString(copy)
                // A wrong name is reported here: the shim has no error for it.
                guard name == expected else {
                    say("element \(viewID): part \(part) is named \"\(name)\", not \"\(expected)\"")
                    invocationsWorked = false
                    continue
                }
                worked = true
                what = "found part \(part), \"\(name)\", in"
            case .selectPart(_, let part):
                worked = actionUIWinUIAutomationSelectPart(view.pointer, Int32(part))
                what = "selected part \(part) of"
            case .toggle:
                // The element's accessible object: a Picker's menu, a Toggle's switch in a Form (not their panel).
                worked = actionUIWinUIAutomationToggle((node.accessibleView ?? view).pointer)
                what = "toggled"
            case .setText(_, let text):
                worked = actionUIWinUIAutomationSetValue(view.pointer, text)
                what = "set the text of"
            case .scroll(_, let x, let y):
                worked = actionUIWinUIScrollViewerScrollTo(view.pointer, x, y)
                what = "scrolled"
            case .scrollRow(_, let row):
                worked = actionUIWinUIListScrollIntoView(view.pointer, Int32(row))
                what = "scrolled to row \(row) of"
            case .expectRowName(_, let row, let expected):
                guard let copy = actionUIWinUIListCopyRowName(view.pointer, Int32(row)) else {
                    worked = false
                    what = "reading the name of row \(row) of"
                    break
                }
                let name = String(cString: copy)
                actionUIWinUIFreeString(copy)
                // A wrong name is reported here: the shim has no error for it.
                guard name == expected else {
                    say("element \(viewID): row \(row) is named \"\(name)\", not \"\(expected)\"")
                    invocationsWorked = false
                    continue
                }
                worked = true
                what = "found row \(row) named \"\(name)\" in"
            case .expectState(_, let key, let expected):
                let shown = node.model.states[key].map { "\($0)" } ?? "(none)"
                // A wrong state is reported here: the shim has no error for it.
                guard shown == expected else {
                    say("element \(viewID): state \(key) is \"\(shown)\", not \"\(expected)\"")
                    invocationsWorked = false
                    continue
                }
                worked = true
                what = "found state \(key) \"\(shown)\" in"
            case .expectLayout(_, let width, let height, let expected):
                ActionUIModel.shared.setElementProperty(windowUUID: "preview", viewID: viewID, propertyName: "frame",
                                                        value: ["width": width, "height": height])
                SyncScheduler.shared.flush()
                guard let content = tree?.view, actionUIWinUIElementUpdateLayout(content.pointer) else {
                    worked = false
                    what = "laying out \(width) x \(height)"
                    break
                }
                let shown = node.model.value as? String ?? "(none)"
                var laidOut = ActionUIWinUIRect(x: 0, y: 0, width: 0, height: 0)
                if let child = node.orderedChildren.first?.outerView {
                    laidOut = child.layoutFrame
                }
                guard shown == expected, laidOut.width > 0, laidOut.height > 0 else {
                    say("element \(viewID): \(width) x \(height) shows the layout \"\(shown)\", its content \(laidOut.width) x \(laidOut.height), not \"\(expected)\"")
                    invocationsWorked = false
                    continue
                }
                worked = true
                what = "found the layout \"\(shown)\" for \(width) x \(height) in"
            case .expectBrush(_, let property, let expected):
                var color = ActionUIWinUIColor()
                guard actionUIWinUIElementBrushColor(view.pointer, property, &color) else {
                    say("element \(viewID): \(WinUIError.last("reading the color it paints"))")
                    invocationsWorked = false
                    continue
                }
                let byte = { (value: Double) in Int((min(max(value, 0), 1) * 255).rounded()) }
                let hex = { (value: Double) -> String in
                    let digits = String(byte(value), radix: 16, uppercase: true)
                    return digits.count < 2 ? "0" + digits : digits
                }
                var shown = "#" + [color.red, color.green, color.blue].map(hex).joined()
                if byte(color.alpha) < 255 {
                    shown += hex(color.alpha)
                }
                // A wrong color is reported here: the shim has no error for it.
                guard shown == expected.uppercased() else {
                    say("element \(viewID): paints \(shown), not \(expected)")
                    invocationsWorked = false
                    continue
                }
                worked = true
                what = "found it painting \(shown) in"
            case .expectAutomation(_, let field, let expected):
                let which: ActionUIWinUIAutomationText
                switch field {
                case "name": which = ActionUIWinUIAutomationName
                case "help": which = ActionUIWinUIAutomationHelpText
                case "accelerator": which = ActionUIWinUIAutomationAcceleratorKey
                default: which = ActionUIWinUIAutomationIdentifier
                }
                guard let copy = actionUIWinUIElementCopyAutomationText((node.accessibleView ?? view).pointer, which) else {
                    say("element \(viewID): \(WinUIError.last("reading its \(field)"))")
                    invocationsWorked = false
                    continue
                }
                let shown = String(cString: copy)
                actionUIWinUIFreeString(copy)
                guard shown == expected else {
                    say("element \(viewID): accessibility \(field) is \"\(shown)\", not \"\(expected)\"")
                    invocationsWorked = false
                    continue
                }
                worked = true
                what = "found accessibility \(field) \"\(shown)\" in"
            case .drag(_, let fromX, let fromY, let toX, let toY):
                worked = window.map { actionUIWinUIWindowSendDrag($0.pointer, view.pointer, fromX, fromY, toX, toY) } ?? false
                what = "dragged from (\(fromX), \(fromY)) to (\(toX), \(toY)) in"
            case .hover(_, let x, let y):
                worked = window.map { actionUIWinUIWindowSendPointerMove($0.pointer, view.pointer, x, y) } ?? false
                what = "moved the pointer to (\(x), \(y)) in"
            case .expectToolTip(_, let expected):
                guard let copy = actionUIWinUIElementCopyOpenToolTips(view.pointer) else {
                    say("element \(viewID): \(WinUIError.last("reading the open tooltips"))")
                    invocationsWorked = false
                    continue
                }
                let shown = String(cString: copy)
                actionUIWinUIFreeString(copy)
                guard shown == (expected == "-" ? "" : expected) else {
                    say("element \(viewID): the open tooltip is \"\(shown)\", not \"\(expected)\"")
                    invocationsWorked = false
                    continue
                }
                worked = true
                what = "found the open tooltip \"\(shown)\" with"
            case .wheel(_, let x, let y, let notchesX, let notchesY):
                worked = window.map { actionUIWinUIWindowSendWheel($0.pointer, view.pointer, x, y, notchesX, notchesY) } ?? false
                what = "turned the wheel (\(notchesX), \(notchesY)) notches at (\(x), \(y)) in"
            case .mouseBack(_, let x, let y):
                worked = window.map { actionUIWinUIWindowSendMouseBack($0.pointer, view.pointer, x, y) } ?? false
                what = "clicked the mouse's back button at (\(x), \(y)) in"
            case .key(_, let key, let modifiers):
                worked = window.map { actionUIWinUIWindowSendKey($0.pointer, view.pointer, key, modifiers) } ?? false
                what = "typed key \(key) with modifiers \(modifiers) in the window of"
            case .expectWidth(_, let expected):
                let width = node.outerView?.layoutFrame.width ?? 0
                // A wrong width is reported here: the shim has no error for it.
                guard abs(width - expected) <= 0.5 else {
                    say("element \(viewID): \(width) wide, not \(expected)")
                    invocationsWorked = false
                    continue
                }
                worked = true
                what = "found \(width) wide"
            case .expectHeight(_, let expected):
                let height = node.outerView?.layoutFrame.height ?? 0
                guard abs(height - expected) <= 0.5 else {
                    say("element \(viewID): \(height) tall, not \(expected)")
                    invocationsWorked = false
                    continue
                }
                worked = true
                what = "found \(height) tall"
            case .expectContentFrame(_, let expectedY, let expectedHeight):
                let frame = node.view?.layoutFrame ?? ActionUIWinUIRect(x: 0, y: 0, width: 0, height: 0)
                guard abs(frame.y - expectedY) <= 0.5, abs(frame.height - expectedHeight) <= 0.5 else {
                    say("element \(viewID): its own object at y \(frame.y), \(frame.height) tall, not at \(expectedY), \(expectedHeight) tall")
                    invocationsWorked = false
                    continue
                }
                worked = true
                what = "found its own object at y \(frame.y), \(frame.height) tall"
            case .invokeMenuItem(_, let index), .toggleMenuItem(_, let index):
                let toggles: Bool
                if case .toggleMenuItem = operation { toggles = true } else { toggles = false }
                if let menu = WinUIObject(adopting: actionUIWinUIMenuButtonCopyMenu(view.pointer)),
                   let item = WinUIObject(adopting: actionUIWinUIMenuCopyItem(menu.pointer, Int32(index))) {
                    worked = toggles ? actionUIWinUIAutomationToggle(item.pointer) : actionUIWinUIAutomationInvoke(item.pointer)
                } else {
                    worked = false
                }
                what = "\(toggles ? "toggled" : "invoked") menu item \(index) of"
            case .setProperty(_, let name, let text):
                // A whole number as an Int, as a host's JSON gives it (scrollTo is read as an Int); true and
                // false as a Bool (disabled, hidden).
                let value: Any
                if text == "true" || text == "false" {
                    value = text == "true"
                } else if let integer = Int(text) {
                    value = integer
                } else if let number = Double(text) {
                    value = number
                } else {
                    value = text
                }
                ActionUIModel.shared.setElementProperty(windowUUID: "preview", viewID: viewID, propertyName: name, value: value)
                worked = true
                what = "set \(name) to \(text) on"
            case .setValue(_, let text):
                let value: Any = Double(text) ?? text
                ActionUIModel.shared.setElementValue(windowUUID: "preview", viewID: viewID, value: value)
                worked = true
                what = "set the value to \(text) of"
            case .setPath(_, let ids):
                worked = ActionUIModel.shared.setElementState(windowUUID: "preview", viewID: viewID, key: "navigationPath", value: ids)
                what = "set the path to \(ids) of"
            case .setState(_, let key, let text):
                let value: Any = text == "true" ? true : text == "false" ? false : (Double(text).map { $0 as Any } ?? text)
                worked = ActionUIModel.shared.setElementState(windowUUID: "preview", viewID: viewID, key: key, value: value)
                what = "set the state \(key) to \(text) of"
            case .wait, .delay, .theme, .waitForState, .waitForLog, .waitForAction:
                continue
            case .addRow(_, let text):
                let columns = text.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
                ActionUIModel.shared.appendElementRows(windowUUID: "preview", viewID: viewID, rows: [columns])
                worked = true
                what = "added the row \(text) to"
            case .addRows(_, let count, let text):
                let rows = (1...max(count, 1)).map { number in
                    text.split(separator: "#", omittingEmptySubsequences: false).joined(separator: String(number))
                        .split(separator: "|", omittingEmptySubsequences: false).map(String.init)
                }
                ActionUIModel.shared.appendElementRows(windowUUID: "preview", viewID: viewID, rows: count > 0 ? rows : [])
                worked = true
                what = "added \(count) rows (\(text)) to"
            }
            if worked {
                say("\(what) \(node.element.type) \(viewID)")
            } else {
                say("element \(viewID): \(WinUIError.last(what))")
                invocationsWorked = false
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(500)) {
            MainActor.assumeIsolated { Preview.shared.reportAndRender() }
        }
    }

    /// What the wait at `operation` waits for, as the lines it prints name it.
    func waitedFor(_ operation: Operation) -> String {
        switch operation {
        case .waitForState(let viewID, let key, let expected, _):
            return "the state \(key) of element \(viewID) to read \"\(expected)\""
        case .waitForLog(let text, _):
            return "a logged message containing \"\(text)\""
        case .waitForAction(let action, _):
            return "the action \(action)"
        default:
            return "nothing"
        }
    }

    /// Whether the condition the wait at `operation` waits for holds now, and what is shown when it does not
    /// (a state's value).
    func conditionHolds(_ operation: Operation) -> (holds: Bool, shown: String?) {
        switch operation {
        case .waitForState(let viewID, let key, let expected, _):
            guard let node = tree?.root.flatMap({ find(viewID, in: $0) }) else {
                return (false, "no such element")
            }
            let shown = node.model.states[key].map { "\($0)" } ?? "(none)"
            return (shown == expected, "state \(key) is \"\(shown)\"")
        case .waitForLog(let text, _):
            return (recordingLogger?.messages.contains { $0.contains(text) } ?? false, nil)
        case .waitForAction(let action, _):
            return (firedActions.contains(action), nil)
        default:
            return (true, nil)
        }
    }

    /// Checks the condition of the wait at `position` every 100 ms until it holds or `deadline` passes (then
    /// it fails), and goes on with the operations after it (or the rendering).
    func waitForCondition(at position: Int, started: DispatchTime, deadline: DispatchTime) {
        let operation = invocations[position]
        let (holds, shown) = conditionHolds(operation)
        let now = DispatchTime.now()
        if !holds, now < deadline {
            DispatchQueue.main.asyncAfter(deadline: now + .milliseconds(100)) {
                MainActor.assumeIsolated { Preview.shared.waitForCondition(at: position, started: started, deadline: deadline) }
            }
            return
        }
        let waited = (now.uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000
        if holds {
            say("waited \(waited) ms for \(waitedFor(operation))")
        } else {
            say("gave up after \(waited) ms waiting for \(waitedFor(operation))" + (shown.map { ": \($0)" } ?? ""))
            invocationsWorked = false
        }
        let next = position + 1
        guard next < invocations.count else {
            // Last: the rendering after the usual settling time.
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(500)) {
                MainActor.assumeIsolated { Preview.shared.reportAndRender() }
            }
            return
        }
        runOperations(from: next)
    }

    /// The node of element `viewID` in the tree under `node`.
    func find(_ viewID: Int, in node: RenderNode) -> RenderNode? {
        if node.element.id == viewID {
            return node
        }
        // A template's ids repeat in every row: the instance made first (the first row's until a row is
        // replaced).
        // A sheet's or popover's tree too, while it is shown.
        for child in node.orderedChildren + node.templateNodes + node.auxiliaryNodes + (node.presentations?.roots ?? []) {
            if let found = find(viewID, in: child) {
                return found
            }
        }
        return nil
    }

    func reportAndRender() {
        if let root = tree?.root {
            report(root, indent: "")
        }
        guard let window else {
            finish()
            return
        }
        // The whole content area, as the window shows it below its title bar.
        let started = actionUIWinUIWindowRenderToPNG(window.pointer, pngPath, { _, succeeded in
            MainActor.assumeIsolated { Preview.shared.renderDone(succeeded) }
        }, nil)
        if !started {
            say(WinUIError.last("starting the render").description)
            finish()
        }
    }

    /// Prints the node's element and frame, then its children's, in the order of the ActionUI JSON.
    func report(_ node: RenderNode, indent: String) {
        // The box's frame in its parent: the element with its padding and frame, as SwiftUI reports one.
        let frame = node.outerView?.layoutFrame ?? ActionUIWinUIRect(x: 0, y: 0, width: 0, height: 0)
        say("\(indent)\(node.element.type) \(node.element.id): (\(frame.x), \(frame.y), \(frame.width), \(frame.height))"
            + (node.templateNodes.isEmpty ? "" : ", \(node.templateNodes.count) template instances"))
        if let limit = maxInstances[node.element.id], node.templateNodes.count > limit {
            say("element \(node.element.id) holds \(node.templateNodes.count) template instances, more than \(limit)")
            instancesWithinLimit = false
        }
        for child in node.orderedChildren + node.templateNodes + node.auxiliaryNodes {
            report(child, indent: indent + "  ")
        }
        // A shown sheet's or popover's tree, its frames in its own content.
        for root in node.presentations?.roots ?? [] {
            say("\(indent)  presented:")
            report(root, indent: indent + "    ")
        }
    }

    func renderDone(_ succeeded: Bool) {
        rendered = succeeded
        say(succeeded ? "rendered \(pngPath)" : WinUIError.last("rendering").description)
        finish()
    }

    /// Closes the window and lets go of every object, then quits; on the UI thread, before
    /// actionUIWinUIRun returns.
    func finish() {
        if let window {
            _ = actionUIWinUIWindowClose(window.pointer)
        }
        tree?.detach()
        tree = nil
        window = nil
        guard millisecondsAfterClosing > 0 else {
            actionUIWinUIQuit()
            return
        }
        // The closing reaches the browser in later turns of the main loop.
        let half = DispatchTimeInterval.milliseconds(millisecondsAfterClosing / 2)
        DispatchQueue.main.asyncAfter(deadline: .now() + half) {
            MainActor.assumeIsolated { Preview.shared.downloads?.windowClosed() }
            DispatchQueue.main.asyncAfter(deadline: .now() + half) { actionUIWinUIQuit() }
        }
    }
}

/// `path` made absolute against the current folder (the C runtime's _wfullpath), or `path` itself when
/// that fails.
func absolutePath(_ path: String) -> String {
    let full = path.withCString(encodedAs: UTF16.self) { _wfullpath(nil, $0, 0) }
    guard let full else { return path }
    defer { free(full) }
    return String(decodingCString: full, as: UTF16.self)
}

/// The folder holding the file at `path` (its absolute form), or nil when it has none.
func jsonFolder(_ path: String) -> String? {
    let absolute = absolutePath(path)
    guard let slash = absolute.lastIndex(where: { $0 == "\\" || $0 == "/" }) else { return nil }
    let folder = String(absolute[..<slash])
    // A drive's root keeps its backslash: "C:" alone is the current folder on drive C.
    return folder.hasSuffix(":") ? folder + "\\" : folder
}

/// The UTF-8 text of the file at `path`, or nil. Through the C runtime's wide calls: its narrow ones
/// read a path in the ANSI code page.
func readFile(_ path: String) -> String? {
    var opened: UnsafeMutablePointer<FILE>?
    let status = path.withCString(encodedAs: UTF16.self) { widePath in
        "rb".withCString(encodedAs: UTF16.self) { wideMode in
            _wfopen_s(&opened, widePath, wideMode)
        }
    }
    guard status == 0, let file = opened else {
        return nil
    }
    defer { fclose(file) }
    var bytes: [UInt8] = []
    var chunk = [UInt8](repeating: 0, count: 65536)
    while true {
        let count = fread(&chunk, 1, chunk.count, file)
        if count == 0 {
            break
        }
        bytes.append(contentsOf: chunk[0..<count])
    }
    return String(decoding: bytes, as: UTF8.self)
}

/// The size of the file at `path`, or -1.
func fileSize(_ path: String) -> Int {
    var opened: UnsafeMutablePointer<FILE>?
    let status = path.withCString(encodedAs: UTF16.self) { widePath in
        "rb".withCString(encodedAs: UTF16.self) { wideMode in
            _wfopen_s(&opened, widePath, wideMode)
        }
    }
    guard status == 0, let file = opened else {
        return -1
    }
    defer { fclose(file) }
    guard fseek(file, 0, SEEK_END) == 0 else {
        return -1
    }
    return Int(ftell(file))
}

/// The destination ids of --set-path's IDS ("-": none), or nil when one is not a number.
func pathIDs(_ text: String) -> [Int]? {
    guard text != "-" else { return [] }
    let ids = text.split(separator: ",").compactMap { Int($0) }
    return ids.count == text.split(separator: ",", omittingEmptySubsequences: false).count ? ids : nil
}

/// --refuse-remote-loads: ActionUI's default policy, except that no LoadableView loads from a server.
struct RefusingRemoteLoads: ActionUITrustPolicy {
    @MainActor func allows(_ capability: ActionUICapability, for origin: JSONContentOrigin) -> Bool {
        if case .load(.remote) = capability {
            return false
        }
        return DefaultTrustPolicy.allowsByDefault(capability, for: origin)
    }
}

/// --allow-user-scripts: ActionUI's default policy, except that any content's WebViews run their user
/// scripts (the script files they may read are still the default policy's).
struct AllowingUserScripts: ActionUITrustPolicy {
    @MainActor func allows(_ capability: ActionUICapability, for origin: JSONContentOrigin) -> Bool {
        if case .webViewUserScripts = capability {
            return true
        }
        return DefaultTrustPolicy.allowsByDefault(capability, for: origin)
    }
}

/// --refuse-media: ActionUI's default policy, except that no VideoPlayer plays an address that is not a
/// local file, the app's own content's included.
struct RefusingMedia: ActionUITrustPolicy {
    @MainActor func allows(_ capability: ActionUICapability, for origin: JSONContentOrigin) -> Bool {
        if case .playMedia = capability {
            return false
        }
        return DefaultTrustPolicy.allowsByDefault(capability, for: origin)
    }
}

/// --refuse-file-links: ActionUI's default policy, except that no content, the app's own included, opens a
/// file: address as a link.
struct RefusingFileLinks: ActionUITrustPolicy {
    @MainActor func allows(_ capability: ActionUICapability, for origin: JSONContentOrigin) -> Bool {
        if case .openLink(let url) = capability, url.isFileURL {
            return false
        }
        return DefaultTrustPolicy.allowsByDefault(capability, for: origin)
    }
}

/// --save-downloads and --cancel-downloads: the host's download handler.
@MainActor
final class DownloadHandler: ActionUIWebViewDownloadHandler {
    enum Answer { case atOnce, after(Int), onceClosed }
    /// Where the files go; nil: each one is refused.
    private let folder: String?
    private let when: Answer
    private var waiting: [@MainActor () -> Void] = []

    init(folder: String?, when: Answer) {
        self.folder = folder
        self.when = when
    }

    private func log(_ message: String) {
        ActionUIModel.shared.logger.log("preview: download \(message)", .info)
    }

    func webViewDownload(_ download: ActionUIWebViewDownload, decide: @escaping @MainActor (ActionUIWebViewDownloadDecision) -> Void) {
        log("asked by element \(download.viewID), \(download.isTrusted ? "trusted" : "less trusted"): \(download.suggestedFilename) "
            + "from \(download.address), type \(download.mimeType ?? "none"), length \(download.expectedLength.map { "\($0)" } ?? "none")")
        let answer: @MainActor () -> Void = { [folder] in
            self.log("answered: \(download.suggestedFilename)")
            decide(folder.map { .save(toPath: $0 + "\\" + download.suggestedFilename) } ?? .cancel)
        }
        switch when {
        case .atOnce:
            answer()
        case .after(let milliseconds):
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(milliseconds)) { MainActor.assumeIsolated { answer() } }
        case .onceClosed:
            waiting.append(answer)
        }
    }

    func webViewDownloadEnded(_ download: ActionUIWebViewDownload, path: String, error: String?) {
        log("ended: \(download.suggestedFilename), \(error.map { "failed: \($0)" } ?? "complete")")
    }

    func windowClosed() {
        let answers = waiting
        waiting = []
        for answer in answers { answer() }
    }
}

/// A logger that keeps every message (for --expect-log) and passes it on.
final class RecordingLogger: ActionUILogger {
    private let inner: any ActionUILogger
    private let recorded = Mutex<[String]>([])

    init(forwardingTo inner: any ActionUILogger) {
        self.inner = inner
    }

    var messages: [String] { recorded.withLock { $0 } }

    func log(_ message: String, _ level: LoggerLevel) {
        recorded.withLock { $0.append(message) }
        inner.log(message, level)
    }
}


/// Runs the preview tool on CommandLine.arguments and exits with its status. `programOptions` are the program's own
/// options, each with what it does before the JSON loads. `registerElements` registers the program's own element types,
/// once, before the JSON loads.
@MainActor
public func runActionUIWinUIPreview(programOptions: [String: @MainActor () -> Void] = [:], registeringElements registerElements: () -> Void) -> Never {
    // Before anything loads a DLL by name: a file named like one in the current folder is never loaded.
    _ = actionUIWinUIRemoveCurrentFolderFromDLLSearch()
    setvbuf(__acrt_iob_func(1), nil, _IONBF, 0)  // stdout, unbuffered: the lines must survive a crash

    let arguments = CommandLine.arguments

    let usage = "usage: ActionUIWinUIPreview UI.json PNG_PATH [WIDTH HEIGHT] [--invoke ID | --invoke-row ID ROW | --invoke-part ID N | --expect-no-part ID N | --expect-part ID N NAME | --select-part ID N | --toggle ID | --set-text ID TEXT | --scroll ID X Y | --scroll-row ID ROW | --expect-row-name ID ROW NAME | --drag ID X1 Y1 X2 Y2 | --hover ID X Y | --wheel ID X Y DX DY | --mouse-back ID X Y | --key ID KEY MODIFIERS | --expect-width ID W | --expect-height ID H | --expect-content-frame ID Y H | --invoke-menu-item ID N | --toggle-menu-item ID N | --set-value ID VALUE | --set-property ID NAME VALUE | --set-path ID IDS | --add-row ID TEXT | --add-rows ID N TEXT | --set-state ID KEY VALUE | --expect-state ID KEY VALUE | --expect-brush ID PART COLOR | --expect-automation ID FIELD TEXT | --expect-tooltip ID TEXT | --delay MS | --wait-for-state ID KEY VALUE MS | --wait-for-log TEXT MS | --wait-for-action ACTION MS | --wait]... [--max-instances ID N]... [--expect-action ACTION]... [--expect-log TEXT]... [--forbid-log TEXT]... [--forbid-action ACTION]... [--on-action ACTION ID TEXT]... [--no-launch] [--windowed-popovers] [--close-key LETTER] [--fetch-limit BYTES] [--save-downloads FOLDER WHEN | --cancel-downloads] [--after-closing MS] [--refuse-remote-loads] [--refuse-media] [--refuse-file-links] [--allow-user-scripts] [--configuration JSON]"
    guard arguments.count >= 3 else {
        print(usage)
        exit(64)
    }
    let preview = Preview.shared
    // Popovers stay inside the window's content, so the rendering includes them.
    NodePresentations.popoversKeptInWindow = true
    // The program's own element types (the preview's add-on probe), before the JSON loads.
    registerElements()
    /// --expect-log: the texts some logged message must contain.
    var expectedLogs: [String] = []
    /// --forbid-log: the texts no logged message may contain.
    var forbiddenLogs: [String] = []
    /// Whether a --wait-for-log reads the logged messages.
    var waitsForLogs = false
    preview.jsonPath = arguments[1]
    // Absolute, since the program changes to the JSON file's folder once it has read it.
    preview.pngPath = absolutePath(arguments[2])
    var index = 3
    if arguments.count >= 5, let width = Double(arguments[3]), let height = Double(arguments[4]) {
        guard width > 0, height > 0 else {
            print("preview: WIDTH and HEIGHT must be positive")
            exit(64)
        }
        preview.contentSize = ActionUIWinUISize(width: width, height: height)
        index = 5
    }
    while index < arguments.count {
        let option = arguments[index]
        if option == "--invoke", index + 1 < arguments.count, let viewID = Int(arguments[index + 1]) {
            preview.invocations.append(.invoke(viewID))
            index += 2
        } else if option == "--invoke-row", index + 2 < arguments.count, let viewID = Int(arguments[index + 1]),
                  let row = Int(arguments[index + 2]) {
            preview.invocations.append(.invokeRow(viewID, row))
            index += 3
        } else if option == "--invoke-part", index + 2 < arguments.count, let viewID = Int(arguments[index + 1]),
                  let part = Int(arguments[index + 2]) {
            preview.invocations.append(.invokePart(viewID, part))
            index += 3
        } else if option == "--expect-no-part", index + 2 < arguments.count, let viewID = Int(arguments[index + 1]),
                  let part = Int(arguments[index + 2]) {
            preview.invocations.append(.expectNoPart(viewID, part))
            index += 3
        } else if option == "--expect-part", index + 3 < arguments.count, let viewID = Int(arguments[index + 1]),
                  let part = Int(arguments[index + 2]) {
            preview.invocations.append(.expectPart(viewID, part, arguments[index + 3]))
            index += 4
        } else if option == "--select-part", index + 2 < arguments.count, let viewID = Int(arguments[index + 1]),
                  let part = Int(arguments[index + 2]) {
            preview.invocations.append(.selectPart(viewID, part))
            index += 3
        } else if option == "--toggle", index + 1 < arguments.count, let viewID = Int(arguments[index + 1]) {
            preview.invocations.append(.toggle(viewID))
            index += 2
        } else if option == "--set-text", index + 2 < arguments.count, let viewID = Int(arguments[index + 1]) {
            preview.invocations.append(.setText(viewID, arguments[index + 2]))
            index += 3
        } else if option == "--scroll", index + 3 < arguments.count, let viewID = Int(arguments[index + 1]),
                  let x = Double(arguments[index + 2]), let y = Double(arguments[index + 3]) {
            preview.invocations.append(.scroll(viewID, x, y))
            index += 4
        } else if option == "--scroll-row", index + 2 < arguments.count, let viewID = Int(arguments[index + 1]),
                  let row = Int(arguments[index + 2]) {
            preview.invocations.append(.scrollRow(viewID, row))
            index += 3
        } else if option == "--expect-row-name", index + 3 < arguments.count, let viewID = Int(arguments[index + 1]),
                  let row = Int(arguments[index + 2]) {
            preview.invocations.append(.expectRowName(viewID, row, arguments[index + 3]))
            index += 4
        } else if option == "--drag", index + 5 < arguments.count, let viewID = Int(arguments[index + 1]),
                  let fromX = Double(arguments[index + 2]), let fromY = Double(arguments[index + 3]),
                  let toX = Double(arguments[index + 4]), let toY = Double(arguments[index + 5]) {
            preview.invocations.append(.drag(viewID, fromX, fromY, toX, toY))
            index += 6
        } else if option == "--hover", index + 3 < arguments.count, let viewID = Int(arguments[index + 1]),
                  let x = Double(arguments[index + 2]), let y = Double(arguments[index + 3]) {
            preview.invocations.append(.hover(viewID, x, y))
            index += 4
        } else if option == "--expect-tooltip", index + 2 < arguments.count, let viewID = Int(arguments[index + 1]) {
            preview.invocations.append(.expectToolTip(viewID, arguments[index + 2]))
            index += 3
        } else if option == "--wheel", index + 5 < arguments.count, let viewID = Int(arguments[index + 1]),
                  let x = Double(arguments[index + 2]), let y = Double(arguments[index + 3]),
                  let notchesX = Double(arguments[index + 4]), let notchesY = Double(arguments[index + 5]) {
            preview.invocations.append(.wheel(viewID, x, y, notchesX, notchesY))
            index += 6
        } else if option == "--mouse-back", index + 3 < arguments.count, let viewID = Int(arguments[index + 1]),
                  let x = Double(arguments[index + 2]), let y = Double(arguments[index + 3]) {
            preview.invocations.append(.mouseBack(viewID, x, y))
            index += 4
        } else if option == "--key", index + 3 < arguments.count, let viewID = Int(arguments[index + 1]),
                  let key = Int32(arguments[index + 2]), let modifiers = UInt32(arguments[index + 3]) {
            preview.invocations.append(.key(viewID, key, modifiers))
            index += 4
        } else if option == "--expect-width", index + 2 < arguments.count, let viewID = Int(arguments[index + 1]),
                  let width = Double(arguments[index + 2]) {
            preview.invocations.append(.expectWidth(viewID, width))
            index += 3
        } else if option == "--expect-height", index + 2 < arguments.count, let viewID = Int(arguments[index + 1]),
                  let height = Double(arguments[index + 2]) {
            preview.invocations.append(.expectHeight(viewID, height))
            index += 3
        } else if option == "--expect-content-frame", index + 3 < arguments.count, let viewID = Int(arguments[index + 1]),
                  let y = Double(arguments[index + 2]), let height = Double(arguments[index + 3]) {
            preview.invocations.append(.expectContentFrame(viewID, y, height))
            index += 4
        } else if option == "--expect-layout", index + 4 < arguments.count, let viewID = Int(arguments[index + 1]),
                  let width = Int(arguments[index + 2]), let height = Int(arguments[index + 3]) {
            preview.invocations.append(.expectLayout(viewID, width, height, arguments[index + 4]))
            index += 5
        } else if option == "--invoke-menu-item", index + 2 < arguments.count, let viewID = Int(arguments[index + 1]),
                  let item = Int(arguments[index + 2]) {
            preview.invocations.append(.invokeMenuItem(viewID, item))
            index += 3
        } else if option == "--toggle-menu-item", index + 2 < arguments.count, let viewID = Int(arguments[index + 1]),
                  let item = Int(arguments[index + 2]) {
            preview.invocations.append(.toggleMenuItem(viewID, item))
            index += 3
        } else if option == "--set-property", index + 3 < arguments.count, let viewID = Int(arguments[index + 1]) {
            preview.invocations.append(.setProperty(viewID, arguments[index + 2], arguments[index + 3]))
            index += 4
        } else if option == "--set-value", index + 2 < arguments.count, let viewID = Int(arguments[index + 1]) {
            preview.invocations.append(.setValue(viewID, arguments[index + 2]))
            index += 3
        } else if option == "--set-path", index + 2 < arguments.count, let viewID = Int(arguments[index + 1]),
                  let ids = pathIDs(arguments[index + 2]) {
            preview.invocations.append(.setPath(viewID, ids))
            index += 3
        } else if option == "--set-state", index + 3 < arguments.count, let viewID = Int(arguments[index + 1]) {
            preview.invocations.append(.setState(viewID, arguments[index + 2], arguments[index + 3]))
            index += 4
        } else if option == "--expect-state", index + 3 < arguments.count, let viewID = Int(arguments[index + 1]) {
            preview.invocations.append(.expectState(viewID, arguments[index + 2], arguments[index + 3]))
            index += 4
        } else if option == "--expect-brush", index + 3 < arguments.count, let viewID = Int(arguments[index + 1]),
                  let property = ["foreground": ActionUIWinUIBrushForeground, "background": ActionUIWinUIBrushBackground,
                                  "fill": ActionUIWinUIBrushFill, "stroke": ActionUIWinUIBrushStroke][arguments[index + 2]] {
            preview.invocations.append(.expectBrush(viewID, property, arguments[index + 3]))
            index += 4
        } else if option == "--expect-automation", index + 3 < arguments.count, let viewID = Int(arguments[index + 1]),
                  ["name", "help", "id", "accelerator"].contains(arguments[index + 2]) {
            preview.invocations.append(.expectAutomation(viewID, arguments[index + 2], arguments[index + 3]))
            index += 4
        } else if option == "--delay", index + 1 < arguments.count, let milliseconds = Int(arguments[index + 1]), milliseconds >= 0 {
            preview.invocations.append(.delay(milliseconds))
            index += 2
        } else if option == "--wait-for-state", index + 4 < arguments.count, let viewID = Int(arguments[index + 1]),
                  let milliseconds = Int(arguments[index + 4]), milliseconds >= 0 {
            preview.invocations.append(.waitForState(viewID, arguments[index + 2], arguments[index + 3], milliseconds))
            index += 5
        } else if option == "--wait-for-log", index + 2 < arguments.count, let milliseconds = Int(arguments[index + 2]), milliseconds >= 0 {
            preview.invocations.append(.waitForLog(arguments[index + 1], milliseconds))
            waitsForLogs = true
            index += 3
        } else if option == "--wait-for-action", index + 2 < arguments.count, let milliseconds = Int(arguments[index + 2]), milliseconds >= 0 {
            preview.invocations.append(.waitForAction(arguments[index + 1], milliseconds))
            index += 3
        } else if option == "--wait" {
            preview.invocations.append(.wait)
            index += 1
        } else if option == "--theme", index + 1 < arguments.count,
                  let theme = ["dark": ActionUIWinUIThemeDark, "light": ActionUIWinUIThemeLight, "default": ActionUIWinUIThemeDefault][arguments[index + 1]] {
            preview.invocations.append(.theme(theme))
            index += 2
        } else if option == "--add-rows", index + 3 < arguments.count, let viewID = Int(arguments[index + 1]),
                  let count = Int(arguments[index + 2]), count >= 0 {
            preview.invocations.append(.addRows(viewID, count, arguments[index + 3]))
            index += 4
        } else if option == "--add-row", index + 2 < arguments.count, let viewID = Int(arguments[index + 1]) {
            preview.invocations.append(.addRow(viewID, arguments[index + 2]))
            index += 3
        } else if option == "--max-instances", index + 2 < arguments.count, let viewID = Int(arguments[index + 1]),
                  let limit = Int(arguments[index + 2]) {
            preview.maxInstances[viewID] = limit
            index += 3
        } else if option == "--expect-action", index + 1 < arguments.count {
            preview.expectedActions.append(arguments[index + 1])
            index += 2
        } else if option == "--expect-log", index + 1 < arguments.count {
            expectedLogs.append(arguments[index + 1])
            index += 2
        } else if option == "--forbid-log", index + 1 < arguments.count {
            forbiddenLogs.append(arguments[index + 1])
            index += 2
        } else if option == "--fetch-limit", index + 1 < arguments.count, let bytes = Int64(arguments[index + 1]), bytes > 0 {
            // A LoadableView's download refused past BYTES (default: the cap on ActionUI JSON).
            LoadableFetch.maximumBytes = bytes
            index += 2
        } else if option == "--configuration", index + 1 < arguments.count {
            // The host's configuration, as JSON (ActionUIConfiguration.set(json:)), before the JSON loads.
            do {
                try ActionUIConfiguration.set(json: arguments[index + 1])
            } catch {
                print("preview: the configuration was refused: \(error)")
                exit(64)
            }
            index += 2
        } else if option == "--save-downloads", index + 2 < arguments.count,
                  arguments[index + 2] == "closed" || Int(arguments[index + 2]).map({ $0 >= 0 }) == true {
            let when = Int(arguments[index + 2])
            preview.downloads = DownloadHandler(folder: arguments[index + 1], when: when.map { $0 == 0 ? .atOnce : .after($0) } ?? .onceClosed)
            ActionUIModel.shared.webViewDownloadHandler = preview.downloads
            index += 3
        } else if option == "--cancel-downloads" {
            preview.downloads = DownloadHandler(folder: nil, when: .atOnce)
            ActionUIModel.shared.webViewDownloadHandler = preview.downloads
            index += 1
        } else if option == "--after-closing", index + 1 < arguments.count, let milliseconds = Int(arguments[index + 1]), milliseconds >= 0 {
            preview.millisecondsAfterClosing = milliseconds
            index += 2
        } else if option == "--refuse-remote-loads" {
            // A host policy that refuses every LoadableView's remote load (ActionUICapability.load).
            ActionUIModel.shared.trustPolicy = RefusingRemoteLoads()
            index += 1
        } else if option == "--allow-user-scripts" {
            // A host policy that lets less-trusted content's WebViews run their user scripts
            // (ActionUICapability.webViewUserScripts).
            ActionUIModel.shared.trustPolicy = AllowingUserScripts()
            index += 1
        } else if option == "--refuse-media" {
            // A host policy that refuses every VideoPlayer's address but a local file
            // (ActionUICapability.playMedia).
            ActionUIModel.shared.trustPolicy = RefusingMedia()
            index += 1
        } else if option == "--refuse-file-links" {
            // A host policy that refuses every link to a local file (ActionUICapability.openLink).
            ActionUIModel.shared.trustPolicy = RefusingFileLinks()
            index += 1
        } else if let apply = programOptions[option] {
            apply()
            index += 1
        } else if option == "--close-key", index + 1 < arguments.count, arguments[index + 1].count == 1,
                  let letter = arguments[index + 1].uppercased().first, ("A"..."Z").contains(letter) {
            preview.closeKey = letter
            index += 2
        } else if option == "--windowed-popovers" {
            NodePresentations.popoversKeptInWindow = false
            index += 1
        } else if option == "--no-launch" {
            // Links log what they would open (the renderer's "Link N: opening URL") and open nothing, so a run
            // starts no browser or other app.
            URLLauncher.launch = { url in
                ActionUIModel.shared.logger.log("preview: not launching \(url) (--no-launch)", .info)
                return true
            }
            index += 1
        } else if option == "--forbid-action", index + 1 < arguments.count {
            preview.forbiddenActions.append(arguments[index + 1])
            index += 2
        } else if option == "--on-action", index + 3 < arguments.count, let viewID = Int(arguments[index + 2]) {
            preview.valuesOnAction[arguments[index + 1]] = (viewID, arguments[index + 3])
            index += 4
        } else {
            print("preview: cannot read the option \(option)")
            print(usage)
            exit(64)
        }
    }
    _ = preview.pngPath.withCString(encodedAs: UTF16.self) { _wremove($0) }
    let recordingLogger = RecordingLogger(forwardingTo: ActionUIModel.shared.logger)
    if !expectedLogs.isEmpty || !forbiddenLogs.isEmpty || waitsForLogs {
        ActionUIModel.shared.logger = recordingLogger
        preview.recordingLogger = recordingLogger
    }

    guard actionUIWinUIInitialize() else {
        print("preview: \(WinUIError.last("initializing the Windows App SDK runtime"))")
        exit(1)
    }
    let ran = actionUIWinUIRun({ _ in
        MainActor.assumeIsolated { Preview.shared.launched() }
    }, nil)
    if !ran {
        print("preview: \(WinUIError.last("running WinUI"))")
    }
    actionUIWinUIShutdown()

    let size = fileSize(preview.pngPath)
    let missing = preview.expectedActions.filter { !preview.firedActions.contains($0) }
    if !missing.isEmpty {
        print("preview: expected actions that did not fire: \(missing)")
    }
    let unlogged = expectedLogs.filter { text in !recordingLogger.messages.contains { $0.contains(text) } }
    if !unlogged.isEmpty {
        print("preview: expected log messages that were not logged: \(unlogged)")
    }
    let loggedForbidden = forbiddenLogs.filter { text in recordingLogger.messages.contains { $0.contains(text) } }
    if !loggedForbidden.isEmpty {
        print("preview: log messages that must not be logged were: \(loggedForbidden)")
    }
    let forbidden = preview.forbiddenActions.filter { preview.firedActions.contains($0) }
    if !forbidden.isEmpty {
        print("preview: actions that must not fire fired: \(forbidden)")
    }
    print("preview: run \(ran ? "ok" : "failed"), rendered \(preview.rendered ? "yes" : "no"), PNG \(size) bytes, actions fired \(preview.firedActions.count)")
    exit(ran && preview.rendered && size > 0 && missing.isEmpty && unlogged.isEmpty && loggedForbidden.isEmpty && forbidden.isEmpty
         && preview.invocationsWorked && preview.instancesWithinLimit ? 0 : 1)
}
