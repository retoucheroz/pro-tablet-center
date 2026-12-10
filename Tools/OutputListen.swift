// Test dinleyicisi: "Wacom Companion" sanal MIDI kaynağını ve UDP 9123'ü dinler, gelenleri zaman damgasıyla yazar.
// Kullanım: swiftc -O Tools/OutputListen.swift -o build/OutputListen && build/OutputListen <saniye>
import CoreMIDI
import Foundation

setvbuf(stdout, nil, _IOLBF, 0)
let secs = Double(CommandLine.arguments.dropFirst().first ?? "10") ?? 10
let t0 = Date()
func ts() -> String { String(format: "%7.3f", Date().timeIntervalSince(t0)) }

var client = MIDIClientRef(), port = MIDIPortRef()
MIDIClientCreateWithBlock("OutputListen" as CFString, &client, nil)
MIDIInputPortCreateWithProtocol(client, "in" as CFString, ._1_0, &port) { listPtr, _ in
    for pkt in listPtr.unsafeSequence() {
        let words = withUnsafeBytes(of: pkt.pointee.words) { Array($0.bindMemory(to: UInt32.self).prefix(Int(pkt.pointee.wordCount))) }
        for w in words {
            print("\(ts()) MIDI \(String(format: "%02X %3d %3d", (w >> 16) & 0xFF, (w >> 8) & 0xFF, w & 0xFF))")
        }
    }
}
var connected: MIDIEndpointRef = 0
Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
    guard connected == 0 else { return }
    for i in 0..<MIDIGetNumberOfSources() {
        let src = MIDIGetSource(i)
        var name: Unmanaged<CFString>?
        MIDIObjectGetStringProperty(src, kMIDIPropertyName, &name)
        if (name?.takeRetainedValue() as String?) == "Wacom Companion" {
            MIDIPortConnectSource(port, src, nil); connected = src
            print("\(ts()) MIDI kaynağa bağlandı")
        }
    }
}

let sock = socket(AF_INET, SOCK_DGRAM, 0)
var addr = sockaddr_in(); addr.sin_family = sa_family_t(AF_INET); addr.sin_port = in_port_t(9123).bigEndian
addr.sin_addr.s_addr = inet_addr("127.0.0.1")
_ = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
Thread.detachNewThread {
    var buf = [UInt8](repeating: 0, count: 2048)
    while true {
        let n = recv(sock, &buf, buf.count, 0)
        guard n > 0 else { continue }
        let b = Array(buf[0..<n])
        var i = 0
        func str() -> String { let z = b[i...].firstIndex(of: 0) ?? b.count; let s = String(decoding: b[i..<z], as: UTF8.self); i = (z + 4) & ~3; return s }
        let a = str(), tags = str()
        var vals: [String] = []
        for t in tags.dropFirst() where i + 4 <= b.count {
            let u = b[i..<i + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }; i += 4
            vals.append(t == "f" ? String(format: "%.3f", Float(bitPattern: u)) : "\(Int32(bitPattern: u))")
        }
        print("\(ts()) OSC \(a) \(tags) \(vals.joined(separator: " "))")
    }
}
RunLoop.main.run(until: Date().addingTimeInterval(secs))
print("\(ts()) bitti")
