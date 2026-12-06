// corne-display-follow: when this Mac receives the "pull display" hotkey (F18),
// switch the monitor to this Mac's input over DDC/CI using m1ddc.
//
// The Corne sends F18 right after selecting this Mac's Bluetooth profile, so
// one key both switches the keyboard and pulls the monitor to the new host.
// (ZMK keeps every bonded host connected and only changes which one receives
// reports, so the Mac never sees a "connected" event to react to.)
//
// Usage: corne-display-follow <input-value>
//   input-value: MCCS VCP 0x60 value for this Mac's port (DP = 15, HDMI1 = 17, HDMI2 = 18)
//
// Uses a Carbon global hotkey, which needs no Input Monitoring or
// Accessibility permission.

import AppKit
import Carbon.HIToolbox

enum Follow {
    static var targetInput = 0
    static var m1ddc = "/opt/homebrew/bin/m1ddc"
    static let hotKeyCode = UInt32(kVK_F18)

    static let queue = DispatchQueue(label: "corne-display-follow")
    static var busy = false

    static func log(_ message: String) {
        let ts = ISO8601DateFormatter().string(from: Date())
        print("\(ts) \(message)")
        fflush(stdout)
    }

    @discardableResult
    static func run(_ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: m1ddc)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return (-1, "failed to run \(m1ddc): \(error)")
        }
        process.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Dell monitors report the input as 0xNNVV; the low byte is the active input.
    static func currentInput() -> Int? {
        let result = run(["get", "input"])
        guard result.status == 0, let raw = Int(result.output) else { return nil }
        return raw & 0xFF
    }

    static func switchToThisMac(reason: String) {
        queue.async {
            guard !busy else { return }
            busy = true
            defer { busy = false }

            if currentInput() == targetInput {
                log("\(reason): monitor already on input \(targetInput)")
                return
            }
            // Right after a switch the DisplayPort link retrains and DDC can
            // briefly fail, so confirm and retry.
            for attempt in 1...5 {
                let result = run(["set", "input", String(targetInput)])
                Thread.sleep(forTimeInterval: 1.5)
                if currentInput() == targetInput {
                    log("\(reason): switched monitor to input \(targetInput) (attempt \(attempt))")
                    return
                }
                log("\(reason): attempt \(attempt) not confirmed (\(result.output))")
            }
            log("\(reason): giving up after 5 attempts")
        }
    }
}

let args = CommandLine.arguments
guard args.count >= 2, let input = Int(args[1]) else {
    FileHandle.standardError.write("usage: corne-display-follow <input-value>\n".data(using: .utf8)!)
    exit(64)
}
Follow.targetInput = input
if let path = ProcessInfo.processInfo.environment["M1DDC"] { Follow.m1ddc = path }

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)

var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
let handlerStatus = InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
    Follow.switchToThisMac(reason: "F18 received")
    return noErr
}, 1, &eventType, nil, nil)

var hotKeyRef: EventHotKeyRef?
let hotKeyID = EventHotKeyID(signature: OSType(0x434F524E), id: 1) // 'CORN'
let registerStatus = RegisterEventHotKey(Follow.hotKeyCode, 0, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)

guard handlerStatus == noErr, registerStatus == noErr else {
    Follow.log("hotkey setup failed (handler \(handlerStatus), register \(registerStatus))")
    exit(1)
}

Follow.log("listening for F18; target input \(Follow.targetInput)")
app.run()
