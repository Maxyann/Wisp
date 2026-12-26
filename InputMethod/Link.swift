import Carbon.HIToolbox
import AppKit

// Never send characters, key codes or a draft. A verified editor that lacks
// AX caret geometry can request one insertion rectangle on plain Tab.
enum Signal: Int32 {
    case activate = 1, edit, dismiss, enter, tab
    // A readiness probe carries no key data and cannot start a request.
    static let tabProbe: Int32 = -1
    static let locatedTab: Int32 = -2
    // Earlier input sources consume only [1], so [2] safely passes through.
    enum Route: UInt8 { case pass = 0, ready = 1, locate = 2 }

    static func probe(_ target: CFMessagePort) -> Route {
        // A delayed readiness probe cannot trigger a request. Never wait for AX.
        var reply: Unmanaged<CFData>?
        let status = CFMessagePortSendRequest(target, tabProbe, nil, 0, 0.05,
                                              CFRunLoopMode.defaultMode.rawValue, &reply)
        let data = reply?.takeRetainedValue() as Data?
        guard status == kCFMessagePortSuccess, let data, data.count == 1, let byte = data.first,
              let route = Route(rawValue: byte) else { return .pass }
        return route
    }

    static func keyDown(_ code: UInt16, flags: NSEvent.ModifierFlags, repeated: Bool, secure: Bool) -> Signal {
        guard !secure, flags.intersection([.command, .control]).isEmpty else { return .dismiss }
        if code == 48 || code == 36 || code == 76 {
            guard !repeated, flags.intersection([.shift, .option, .function]).isEmpty else { return .dismiss }
            return code == 48 ? .tab : .enter
        }
        return [53, 115, 116, 119, 121, 123, 124, 125, 126].contains(code) ? .dismiss : .edit
    }
    static let bundle = "org.wordhint.inputmethod.English"
    static let name = (bundle + ".assistant." + String(getuid())) as CFString
    static var selected: Bool {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let p = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return false }
        return Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String == bundle
    }
}

/// Geometry for one collapsed insertion point. The local wire format is
/// exactly six numbers. It has no variable-length field for text or names.
struct InputCaret: Equatable {
    static let packetSize = 6 * MemoryLayout<Double>.size
    let pid: pid_t
    let cursor: Int
    let rect: CGRect // top-left global coordinates, matching AX

    init?(pid: pid_t, cursor: Int, rect: CGRect) {
        guard pid > 0, cursor > 0, cursor != NSNotFound,
              rect.origin.x.isFinite, rect.origin.y.isFinite,
              (0...8).contains(rect.size.width), (4...128).contains(rect.size.height) else { return nil }
        self.pid = pid
        self.cursor = cursor
        self.rect = rect
    }

    static func locate(pid: pid_t, selection: NSRange, marked: NSRange, screenTop: CGFloat,
                       firstRect: (NSRange, inout NSRange) -> CGRect) -> InputCaret? {
        guard selection.length == 0, selection.location > 0, selection.location != NSNotFound,
              marked.location == NSNotFound || marked.length == 0 else { return nil }
        var actual = NSRange(location: NSNotFound, length: 0)
        var rect = firstRect(selection, &actual)
        guard actual == selection else { return nil }
        // IMK reports the insertion line's top edge as the origin. Subtracting
        // the height again places the hint a full line above the caret.
        rect.origin.y = screenTop - rect.origin.y
        return InputCaret(pid: pid, cursor: selection.location, rect: rect)
    }

    var packet: Data {
        let values = [Double(pid), Double(cursor), Double(rect.minX), Double(rect.minY),
                      Double(rect.width), Double(rect.height)]
        return values.withUnsafeBytes { Data($0) }
    }

    init?(packet: Data) {
        var values = [Double](repeating: 0, count: 6)
        guard packet.count == Self.packetSize else { return nil }
        _ = values.withUnsafeMutableBytes { packet.copyBytes(to: $0) }
        guard let pid = pid_t(exactly: values[0]), let cursor = Int(exactly: values[1]) else { return nil }
        self.init(pid: pid, cursor: cursor,
                  rect: CGRect(x: values[2], y: values[3], width: values[4], height: values[5]))
    }
}
