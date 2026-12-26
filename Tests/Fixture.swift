import AppKit
import WebKit

// Exercise the installed input source's real IMK client. Suppress only AX
// rectangles, leaving the NSTextInputClient implementation untouched.
private final class NativeCaretField: NSTextView {
    override func accessibilityFrame(for range: NSRange) -> NSRect { .zero }
}

// A separate test-only app. It owns all fields and accepts synthetic edit
// commands solely over its parent's pipe. No system-wide synthetic key events.
@main
final class Fixture: NSObject, NSApplicationDelegate, WKNavigationDelegate, NSTextViewDelegate {
    var window: NSWindow!
    var view: NSTextView!
    var web: WKWebView!
    var password: NSSecureTextField!
    var search: NSSearchField!
    var other: NSTextView!
    var webMode = CommandLine.arguments.contains("webkit")
    var clearOnReturn = false
    static let instance = Fixture()
    static func main() {
        let app = NSApplication.shared
        app.delegate = instance
        app.setActivationPolicy(.regular)
        app.run()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 290),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Wisp · Synthetic controls"
        window.center()
        if webMode {
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            web = WKWebView(frame: window.contentView!.bounds, configuration: config)
            web.navigationDelegate = self
            window.contentView = web
            let page = """
            <!doctype html><meta charset="utf-8">
            <style>body{padding:20px}textarea,div{display:block;width:490px;height:60px;font:17px system-ui;border:1px solid silver}</style>
            <textarea id="editor" spellcheck="false"></textarea>
            <div contenteditable="true" id="rich" spellcheck="false"></div>
            <input type="password" id="password"><input type="search" id="search">
            <textarea id="other">OTHER_FIELD_SYNTHETIC_CANARY</textarea>
            """
            web.loadHTMLString(page, baseURL: nil)
        } else {
            let frame = NSRect(x: 20, y: 170, width: 550, height: 70)
            view = CommandLine.arguments.contains("--imk-caret") ? NativeCaretField(frame: frame) : NSTextView(frame: frame)
            view.font = .systemFont(ofSize: 18)
            view.isAutomaticSpellingCorrectionEnabled = false
            view.isContinuousSpellCheckingEnabled = false
            view.isRichText = false
            view.delegate = self
            other = NSTextView(frame: NSRect(x: 20, y: 10, width: 400, height: 45))
            other.string = "OTHER_FIELD_SYNTHETIC_CANARY"
            password = NSSecureTextField(frame: NSRect(x: 20, y: 95, width: 190, height: 26))
            search = NSSearchField(frame: NSRect(x: 240, y: 95, width: 190, height: 26))
            for field in [view!, other!, password!, search!] as [NSView] {
                window.contentView?.addSubview(field)
            }
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if !webMode { ready() }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { ready() }
    func ready() {
        if webMode { window.makeFirstResponder(web) }
        else { window.makeFirstResponder(view) }
        print("ready"); fflush(stdout)
        DispatchQueue.global().async {
            while let line = readLine() {
                DispatchQueue.main.async { self.command(line) }
            }
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
    func command(_ line: String) {
        let fields = line.components(separatedBy: "|")
        let key = fields[0]
        let before = fields.count >= 2 ? fields[1] : ""
        let after = fields.count >= 3 ? fields[2] : ""
        if key == "clear-on-return" {
            clearOnReturn = true
            if !webMode { ack(true); return }
            web.evaluateJavaScript("""
                document.getElementById('rich').addEventListener('keydown', e => {
                    if (e.key !== 'Enter' || e.shiftKey) return;
                    e.preventDefault();
                    e.currentTarget.textContent = '';
                    getSelection().collapse(e.currentTarget, 0);
                    e.currentTarget.dispatchEvent(new Event('input', {bubbles:true}));
                });
            """) { _, error in self.ack(error == nil) }
            return
        }
        if key == "ime-select" {
            selectInputMethod(attempts: 20)
            return
        }
        if key == "ime-active" {
            ack((window.firstResponder as? NSView)?.inputContext?.selectedKeyboardInputSource == "org.wordhint.inputmethod.English")
            return
        }
        if key == "type" {
            // Feed only this fixture's own AppKit window. No global event posting.
            guard NSApp.isActive, window.isKeyWindow else { ack(false); return }
            let codes: [UInt16] = [0,11,8,2,14,3,5,4,34,38,40,37,46,45,31,35,12,15,1,17,32,9,13,7,16,6]
            let keys = Dictionary(uniqueKeysWithValues: zip("abcdefghijklmnopqrstuvwxyz .,';↵↩~⇥⇤",
                                                             codes + [49,47,43,39,41,36,36,51,48,48]))
            func typeNext(_ remaining: Substring) {
                guard let c = remaining.first else { self.ack(true); return }
                // ↵ and ↩ are Return and Shift+Return, ⇥ and ⇤ are Tab and
                // Shift+Tab. ~ is Backspace. Reject unsupported fixture keys.
                guard let code = keys[Character(c.lowercased())] else { self.ack(false); return }
                // Local NSEvent objects bypass the system input manager. Post to
                // this isolated fixture PID only, never the global event stream.
                for down in [true, false] {
                    guard NSApp.isActive, self.window.isKeyWindow,
                          let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
                    else { self.ack(false); return }
                    event.flags = c.isUppercase || "↩⇤".contains(c) ? .maskShift : []
                    event.postToPid(getpid())
                }
                // Give the client its normal event loop between keys, including the
                // first asynchronous WebKit input-context activation.
                let delay = remaining.count == before.count ? 0.17 : 0.024
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { typeNext(remaining.dropFirst()) }
            }
            typeNext(before[...])
            return
        }
        if webMode {
            if key == "select" {
                web.evaluateJavaScript("getSelection().selectAllChildren(document.getElementById('rich'))") {
                    _, error in self.ack(error == nil)
                }
                return
            }
            guard ["rich","password","search","editor"].contains(key) else { ack(false); return }
            let value = String(data: try! JSONEncoder().encode(before + after), encoding: .utf8)!
            let js = """
            (function(){const f=document.getElementById('\(key)');f.focus();
            if(f.isContentEditable){f.textContent=\(value);getSelection().collapse(f.firstChild || f,\(before.utf16.count));}
            else {f.value=\(value);f.setSelectionRange(\(before.utf16.count),\(before.utf16.count));}
            f.dispatchEvent(new Event('input',{bubbles:true}));})()
            """
            web.evaluateJavaScript(js) { _, error in self.ack(error == nil) }
        } else {
            switch key {
            case "password": window.makeFirstResponder(password)
            case "search": window.makeFirstResponder(search)
            case "editor":
                window.makeFirstResponder(view)
                view.string = before + after
                view.setSelectedRange(NSRange(location: before.utf16.count, length: 0))
                view.didChangeText()
            case "select":
                view.setSelectedRange(NSRange(location: 0, length: 2))
            default: break
            }
            ack(true)
        }
    }
    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard clearOnReturn, textView === view, selector == #selector(NSResponder.insertNewline(_:)) else { return false }
        textView.string = ""
        textView.didChangeText()
        return true
    }
    // WebKit can acknowledge DOM focus before its input context is ready.
    func selectInputMethod(attempts: Int) {
        guard NSApp.isActive, window.isKeyWindow else { ack(false); return }
        guard let context = (window.firstResponder as? NSView)?.inputContext else {
            guard attempts > 0 else { ack(false); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                self.selectInputMethod(attempts: attempts - 1)
            }
            return
        }
        if context.selectedKeyboardInputSource != "org.wordhint.inputmethod.English" {
            context.selectedKeyboardInputSource = "org.wordhint.inputmethod.English"
        }
        ack(true)
    }
    func ack(_ ok: Bool) { print(ok ? "ok" : "error"); fflush(stdout) }
}
