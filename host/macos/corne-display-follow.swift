// corne-display-follow: when this Mac receives the "pull display" hotkey (F18),
// switch each monitor to the input this Mac is plugged into, over DDC/CI (m1ddc).
//
// The Corne sends F18 right after selecting this Mac's Bluetooth profile, so
// one key both switches the keyboard and pulls the monitors to the new host.
// (ZMK keeps every bonded host connected and only changes which one receives
// reports, so the Mac never sees a "connected" event to react to.)
//
// Usage: corne-display-follow <rule>...
//   rule = <model-substring>=<input>   e.g. P2719H=15 S2421HGF=17
//        | <input>                     same input for every display, e.g. 15
//   Inputs are MCCS VCP 0x60 values: DP = 15, HDMI1 = 17, HDMI2 = 18.
//   The model is matched case-insensitively against `m1ddc display list` names.
//   Displays that match no rule are left alone.
//
// Uses a Carbon global hotkey, which needs no Input Monitoring or
// Accessibility permission.

import AppKit
import Carbon.HIToolbox

struct Rule {
    let match: String?  // nil = every display
    let input: Int
}

struct Display {
    let index: Int
    let name: String
}

enum Follow {
    static var rules: [Rule] = []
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

    /// Parses `m1ddc display list` lines like "[1] DELL P2719H (E7A7...)".
    static func displays() -> [Display] {
        run(["display", "list"]).output.split(separator: "\n").compactMap { line in
            let text = String(line)
            guard text.hasPrefix("["), let close = text.firstIndex(of: "]"),
                  let index = Int(text[text.index(after: text.startIndex)..<close]) else { return nil }
            var name = text[text.index(after: close)...].trimmingCharacters(in: .whitespaces)
            if let paren = name.lastIndex(of: "(") { name = name[..<paren].trimmingCharacters(in: .whitespaces) }
            return Display(index: index, name: name)
        }
    }

    static func target(for display: Display) -> Int? {
        rules.first { rule in
            guard let match = rule.match else { return true }
            return display.name.range(of: match, options: .caseInsensitive) != nil
        }?.input
    }

    /// Dell monitors report the input as 0xNNVV; the low byte is the active input.
    static func currentInput(_ display: Display) -> Int? {
        let result = run(["display", String(display.index), "get", "input"])
        guard result.status == 0, let raw = Int(result.output) else { return nil }
        return raw & 0xFF
    }

    static func pull(_ display: Display, to input: Int, reason: String) {
        let label = "\(reason) [\(display.name)]"
        if currentInput(display) == input {
            log("\(label): already on input \(input)")
            return
        }
        // Right after a switch the video link retrains and DDC can briefly
        // fail, so confirm and retry.
        for attempt in 1...5 {
            let result = run(["display", String(display.index), "set", "input", String(input)])
            Thread.sleep(forTimeInterval: 1.5)
            if currentInput(display) == input {
                log("\(label): switched to input \(input) (attempt \(attempt))")
                return
            }
            log("\(label): attempt \(attempt) not confirmed (\(result.output))")
        }
        log("\(label): giving up after 5 attempts")
    }

    static func pullAll(reason: String) {
        queue.async {
            guard !busy else { return }
            busy = true
            defer { busy = false }

            let found = displays()
            if found.isEmpty { log("\(reason): no DDC displays found") }
            let group = DispatchGroup()
            for display in found {
                guard let input = target(for: display) else {
                    log("\(reason) [\(display.name)]: no rule, left alone")
                    continue
                }
                // Displays switch in parallel so a slow one does not delay the rest.
                DispatchQueue.global().async(group: group) { pull(display, to: input, reason: reason) }
            }
            group.wait()
        }
    }
}

let ruleArgs = Array(CommandLine.arguments.dropFirst())
for arg in ruleArgs {
    let parts = arg.split(separator: "=", maxSplits: 1).map(String.init)
    if parts.count == 2, let input = Int(parts[1]) {
        Follow.rules.append(Rule(match: parts[0], input: input))
    } else if parts.count == 1, let input = Int(parts[0]) {
        Follow.rules.append(Rule(match: nil, input: input))
    } else {
        FileHandle.standardError.write("bad rule '\(arg)'; use MODEL=INPUT or INPUT\n".data(using: .utf8)!)
        exit(64)
    }
}
guard !Follow.rules.isEmpty else {
    FileHandle.standardError.write("usage: corne-display-follow <MODEL=INPUT|INPUT>...\n".data(using: .utf8)!)
    exit(64)
}
if let path = ProcessInfo.processInfo.environment["M1DDC"] { Follow.m1ddc = path }

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)

var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
let handlerStatus = InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
    Follow.pullAll(reason: "F18 received")
    return noErr
}, 1, &eventType, nil, nil)

var hotKeyRef: EventHotKeyRef?
let hotKeyID = EventHotKeyID(signature: OSType(0x434F524E), id: 1) // 'CORN'
let registerStatus = RegisterEventHotKey(Follow.hotKeyCode, 0, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)

guard handlerStatus == noErr, registerStatus == noErr else {
    Follow.log("hotkey setup failed (handler \(handlerStatus), register \(registerStatus))")
    exit(1)
}

let ruleText = Follow.rules.map { "\($0.match ?? "*")=\($0.input)" }.joined(separator: " ")
Follow.log("listening for F18; rules: \(ruleText)")
app.run()
