// 시험용 입력 창. 붙여 넣어진 글을 파일로 내보내, 받아쓴 글이 실제로 들어갔는지 확인할 수 있게 한다.
// 인자: <글을 쓸 파일>. 같은 폴더에 "<파일>.clear" 가 생기면 내용을 비운다.
import AppKit
final class Delegate: NSObject, NSApplicationDelegate, NSTextViewDelegate {
    var window: NSWindow!
    var textView: NSTextView!
    let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSTemporaryDirectory() + "catcher.txt"
    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu(); let appItem = NSMenuItem(); appItem.submenu = NSMenu(); menu.addItem(appItem)
        let editItem = NSMenuItem(); let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit; menu.addItem(editItem); NSApp.mainMenu = menu
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 240), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "술술 시험용 입력 창 (자동 시험 중)"
        let scroll = NSTextView.scrollableTextView()
        textView = scroll.documentView as? NSTextView
        textView.delegate = self; textView.isRichText = false; textView.font = .systemFont(ofSize: 15)
        window.contentView = scroll; window.center(); window.makeKeyAndOrderFront(nil); window.makeFirstResponder(textView)
        NSApp.activate(ignoringOtherApps: true)
        write()
        Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [self] _ in
            let flag = out + ".clear"
            if FileManager.default.fileExists(atPath: flag) {
                textView.string = ""; write(); try? FileManager.default.removeItem(atPath: flag)
            }
        }
    }
    func textDidChange(_ notification: Notification) { write() }
    func write() { try? textView.string.write(toFile: out, atomically: true, encoding: .utf8) }
}
let app = NSApplication.shared
let delegate = Delegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
