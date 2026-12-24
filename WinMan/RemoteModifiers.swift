import Cocoa

// A system may emit both a key transition and a flags change for one press.
struct CapsPress {
    var last = -Double.infinity
    var keyHeld = false
    mutating func consume(_ type: CGEventType, now: Double, repeatKey: Bool) -> Bool {
        if type == .keyUp {
            keyHeld = false
            last = now
            return false
        }
        if repeatKey || keyHeld { return false }
        if type == .keyDown { keyHeld = true }
        guard now - last > 0.125 else { return false }
        last = now
        return true
    }
}
struct RemoteStroke {
    let key: CGKeyCode
    let type: CGEventType
    let flags: CGEventFlags
    func make() -> CGEvent? {
        let down = type == .keyDown || (type == .flagsChanged && !flags.isEmpty)
        guard let e = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down) else { return nil }
        e.type = type
        e.flags = flags
        return e
    }
}
func switchSequence(shift: Bool) -> [RemoteStroke] {
    let ctrl = CGEventFlags(rawValue: CGEventFlags.maskControl.rawValue | 0x1)
    let combo = shift ? ctrl.union(CGEventFlags(rawValue: CGEventFlags.maskShift.rawValue | 0x2)) : ctrl
    var steps = [RemoteStroke(key: 59, type: .flagsChanged, flags: ctrl)]
    if shift { steps.append(RemoteStroke(key: 56, type: .flagsChanged, flags: combo)) }
    steps.append(RemoteStroke(key: 49, type: .keyDown, flags: combo))
    steps.append(RemoteStroke(key: 49, type: .keyUp, flags: combo))
    if shift { steps.append(RemoteStroke(key: 56, type: .flagsChanged, flags: ctrl)) }
    steps.append(RemoteStroke(key: 59, type: .flagsChanged, flags: []))
    return steps
}
