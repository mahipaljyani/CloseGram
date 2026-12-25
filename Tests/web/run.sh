#!/bin/zsh
# Checks the injected script against a fake Instagram page, in WebKit on this Mac.
#   Tests/web/run.sh              tests Sources/InjectedScript.swift as it is on disk
#   Tests/web/run.sh HEAD         tests the version in a git commit, for comparing (or give a .swift file)
#   ONLY=scroll Tests/web/run.sh  runs the scenarios whose name contains "scroll"
# The script is compiled in from the app's own source file, so the two can't drift apart.
set -e
cd "$(dirname "$0")/../.."
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT

if [[ -f "$1" ]]; then
  cp "$1" "$OUT/InjectedScript.swift"
  cp Sources/Settings.swift "$OUT/Settings.txt"
elif [[ -n "$1" ]]; then
  git show "$1:Sources/InjectedScript.swift" > "$OUT/InjectedScript.swift"
  git show "$1:Sources/Settings.swift" > "$OUT/Settings.txt"
else
  cp Sources/InjectedScript.swift "$OUT/InjectedScript.swift"
  cp Sources/Settings.swift "$OUT/Settings.txt"
fi
cp Tests/web/main.swift "$OUT/main.swift"

swiftc -swift-version 5 -O "$OUT/main.swift" "$OUT/InjectedScript.swift" -o "$OUT/webtest"
"$OUT/webtest" Tests/web "$OUT/Settings.txt"
