#!/bin/zsh
# Run the real settings window in isolated processes without requesting any macOS permissions.
set -e
cd "$(dirname "$0")/.."
swift build
bin=$(swift build --show-bin-path)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
sed '/^let app = NSApplication.shared/,/^app.run()/d' Komori/Sources/main.swift > "$scratch/main.swift"
cat >> "$scratch/main.swift" <<'SWIFT'

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let settings = SettingsWindow.shared
func visible() -> NSWindow? {
  app.windows.first { $0.isVisible && $0.styleMask.contains(.titled) }
}
DispatchQueue.main.async {
  settings.restoreAfterPermissionChange()
  switch CommandLine.arguments[1] {
  case "prompt":
    precondition(visible() == nil)
    settings.show(.permissions)
    settings.permissionWillPrompt()
    settings.show()
    precondition(visible()?.title == L("Разрешения"))
  case "restore":
    precondition(visible()?.title == L("Разрешения"))
    precondition(visible()?.hidesOnDeactivate == false)
    settings.permissionWillPrompt()
    settings.show(.shelf)
  case "close":
    precondition(visible()?.title == L("Полка"))
    settings.permissionWillPrompt()
    visible()?.performClose(nil)
    precondition(visible() == nil)
    settings.permissionWillPrompt()
  case "blocked":
    let permissions = Permissions.shared
    let gate = DispatchSemaphore(value: 0)
    permissions.probe("automation", read: {
      precondition(gate.wait(timeout: .now() + 5) == .success, "Another probe blocked the queue")
      return .denied
    }) { state in
      precondition(state == .denied)
      print("Independent permission probes passed")
      app.terminate(nil)
    }
    permissions.probe("automation", read: { fatalError("Duplicate poll") }) { _ in }
    var completed = Set<String>()
    for key in ["folders", "screen"] {
      permissions.probe(key, read: { .granted }) { state in
        precondition(state == .granted)
        completed.insert(key)
        if completed.count == 2 { gate.signal() }
      }
    }
    return
  case "closed":
    precondition(visible() == nil)
  default: fatalError()
  }
  UserDefaults.standard.synchronize()
  print("Settings test passed", CommandLine.arguments[1])
  app.terminate(nil)
}
app.run()
SWIFT
sources=(Komori/Sources/**/*.swift)
testbin="$scratch/KomoriSettingsTest-$(uuidgen)"
swiftc -j 6 -module-name Komori -target "$(uname -m)-apple-macosx15.0" \
  -I "$bin" -F "$bin" -Xlinker -rpath -Xlinker "$bin" \
  "$scratch/main.swift" "${(@)sources:#Komori/Sources/main.swift}" "$bin/KomoriCore.o" -o "$testbin"
for phase in prompt restore close closed blocked; do
  "$testbin" "$phase"
done
