// nexus-native-host — native messaging host for the Nexus browser extensions.
//
// Launched by Chrome/Chromium/Brave/Edge/Firefox (see NativeHostManifestInstaller).
// Protocol: 4-byte little-endian length + UTF-8 JSON on stdin/stdout, forwarded to the
// app's Unix domain socket. stdout carries protocol frames only; diagnostics go to os_log.
//
// Environment:
//   NEXUS_IPC_SOCKET     socket path override (tests/development)
//   NEXUS_IPC_NO_LAUNCH  "1" disables launching the app when it is not running
import Darwin
import Foundation
import NexusBrowserBridge
import NexusCore

// A browser closing the pipe must surface as EPIPE, not kill the process.
signal(SIGPIPE, SIG_IGN)

let environment = ProcessInfo.processInfo.environment
let launcher: (any AppLaunching)? = environment["NEXUS_IPC_NO_LAUNCH"] == "1" ? nil : SystemAppLauncher()
let client = IPCClient(
    configuration: IPCClient.Configuration(socketURL: IPCClient.defaultSocketURL(environment: environment)),
    launcher: launcher
)
NexusLog.browser.info("Native host started")
exit(NativeHostRelay(client: client).run())
