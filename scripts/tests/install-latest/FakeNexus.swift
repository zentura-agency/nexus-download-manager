// Fake Nexus app for scripts/tests/install-latest/run.sh. Never installed outside the test sandbox.
import AppKit
import Foundation
// Fake Nexus for install-script tests: behaviour comes from Contents/Resources/mode.
let res = Bundle.main.resourceURL!
func read(_ n: String) -> String { (try? String(contentsOf: res.appendingPathComponent(n), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
let mode = read("mode"), sock = read("socket"), data = read("datadir")
final class D: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_ n: Notification) {
    if !data.isEmpty {
      if let h = FileHandle(forWritingAtPath: data + "/database.sqlite") { h.seekToEndOfFile(); h.write("touched-by-\(read("build"))\n".data(using: .utf8)!); h.closeFile() }
    }
    if mode == "crash" { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { exit(3) } ; return }
    if mode == "nosocket" { return }
    unlink(sock)
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    var addr = sockaddr_un(); addr.sun_family = sa_family_t(AF_UNIX)
    _ = withUnsafeMutableBytes(of: &addr.sun_path) { p in for (i, b) in sock.utf8CString.prefix(p.count).enumerated() { p[i] = UInt8(bitPattern: b) } }
    _ = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    listen(fd, 1)
  }
}
let d = D(); NSApplication.shared.delegate = d; NSApplication.shared.setActivationPolicy(.prohibited); NSApplication.shared.run()
