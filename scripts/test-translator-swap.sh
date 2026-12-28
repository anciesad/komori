#!/bin/zsh
# Exercise the app's observable model in a separate process with its own defaults.
set -e
cd "$(dirname "$0")/.."
swift build
bin=$(swift build --show-bin-path)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
sed '/^let app = NSApplication.shared/,/^app.run()/d' Komori/Sources/main.swift > "$scratch/main.swift"
cat >> "$scratch/main.swift" <<'SWIFT'

func checkSwap() {
  let tr = TabTranslator.shared
  let ru = Locale.Language(identifier: "ru"), en = Locale.Language(identifier: "en")
  tr.fromChoice = ru
  tr.to = en
  tr.input = "Привет"
  tr.run()
  tr.clear()
  for i in 1...10 {
    tr.swap()
    precondition(tr.fromChoice == (i.isMultiple(of: 2) ? ru : en))
    precondition(tr.actualTo == (i.isMultiple(of: 2) ? en : ru))
    precondition(tr.to == tr.actualTo)
  }
  tr.input = "Привет"
  tr.run()
  tr.swap()
  precondition(tr.actualTo == ru && tr.fromChoice == en)
  tr.input = ""
  tr.swap()
  precondition(tr.actualTo == en && tr.fromChoice == ru)
  print("Translator swap passed")
}
checkSwap()
SWIFT
sources=(Komori/Sources/**/*.swift)
swiftc -j 6 -module-name Komori -target "$(uname -m)-apple-macosx15.0" \
  -I "$bin" -F "$bin" -Xlinker -rpath -Xlinker "$bin" \
  "$scratch/main.swift" "${(@)sources:#Komori/Sources/main.swift}" "$bin/KomoriCore.o" -o "$scratch/KomoriSwapTest"
"$scratch/KomoriSwapTest"
