import Cocoa

@main
struct RemoteKeyboardTests {
    static func main() {
        var delivered: [(Int64, CGEventType, CGEventFlags)] = []
        let remote = RemoteKeyboard { event, pid in
            precondition(pid == 12345)
            delivered.append((event.getIntegerValueField(.keyboardEventKeycode), event.type, event.flags))
        }
        precondition(!remote.active && !remote.ownsKeyboard)
        func flag(_ code: CGKeyCode, _ flags: CGEventFlags) -> Bool {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!
            event.type = .flagsChanged
            event.flags = flags
            return remote.special(event, .flagsChanged, 12345)
        }
        precondition(!flag(55, .maskCommand) && !flag(59, .maskControl))
        for _ in 0..<2 {
            precondition(flag(54, CGEventFlags(rawValue: 0x100010)))
            precondition(flag(54, []))
        }
        precondition(delivered.map { $0.0 } == [54, 54, 54, 54])
        precondition(delivered.map { $0.2.contains(.maskCommand) } == [true, false, true, false])
        precondition(flag(57, []) && flag(57, []))
        precondition(delivered.dropFirst(4).map { $0.0 } == [59, 49, 49, 59])
        precondition(delivered.last!.2.isEmpty)
        precondition(switchSequence(shift:true).map { $0.key } == [59, 56, 49, 49, 56, 59])
        precondition(RemoteKeyboard.isEmergencyStop(.keyDown, 53, [.maskControl, .maskAlternate]))
        precondition(!RemoteKeyboard.isEmergencyStop(.keyDown, 53, [.maskControl]))
        precondition(!RemoteKeyboard.isEmergencyStop(.keyUp, 53, [.maskControl, .maskAlternate]))
        var caps = CapsPress()
        precondition(caps.consume(.keyDown, now: 1, repeatKey: false))
        precondition(!caps.consume(.keyDown, now: 2, repeatKey: true))
        precondition(!caps.consume(.keyUp, now: 3, repeatKey: false))
        precondition(caps.consume(.flagsChanged, now: 4, repeatKey: false))
        print("RemoteKeyboardTests passed")
    }
}
