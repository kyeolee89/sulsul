// 시험용 합성 키 입력.
//   keytool tap <초>      오른쪽 Option을 눌렀다 뗀다
//   keytool combo <초>    오른쪽 Option을 누른 채 왼쪽 Shift를 눌렀다 뗀다(조합 키 흉내)
//   keytool key <키코드>   일반 키 하나를 눌렀다 뗀다
import CoreGraphics
import Foundation
let args = CommandLine.arguments
let source = CGEventSource(stateID: .hidSystemState)
func flags(_ keyCode: Int64, _ raw: UInt64) {
    guard let event = CGEvent(source: source) else { return }
    event.type = .flagsChanged
    event.setIntegerValueField(.keyboardEventKeycode, value: keyCode)
    event.flags = CGEventFlags(rawValue: raw)
    event.post(tap: .cghidEventTap)
}
let optionDown: UInt64 = 0x80000 | 0x40 | 0x100
let none: UInt64 = 0x100
switch args.count > 1 ? args[1] : "" {
case "tap":
    flags(61, optionDown); Thread.sleep(forTimeInterval: Double(args[2]) ?? 0.1); flags(61, none)
case "combo":
    let hold = Double(args[2]) ?? 0.3
    flags(61, optionDown); Thread.sleep(forTimeInterval: hold / 3)
    flags(56, optionDown | 0x20000 | 0x2); Thread.sleep(forTimeInterval: hold / 3)
    flags(56, optionDown); Thread.sleep(forTimeInterval: hold / 3)
    flags(61, none)
case "key":
    let code = CGKeyCode(args[2]) ?? 53
    CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true)?.post(tap: .cghidEventTap)
    Thread.sleep(forTimeInterval: 0.03)
    CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)?.post(tap: .cghidEventTap)
default:
    print("usage: keytool tap|combo|key ...")
}
