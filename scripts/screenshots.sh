#!/bin/zsh
# Takes a screenshot of each screen with made-up data (demo mode) and saves
# them in docs/screenshots. Only the ReviewPing window is captured, never the
# rest of the screen. Your own ReviewPing, its PR list and settings are left alone.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build --product ReviewPing
app=.build/debug/ReviewPing
out=docs/screenshots
mkdir -p "$out"

# Prints the ID of the given process's largest window.
finder=$(mktemp -d)/window.swift
cat > "$finder" <<'EOF'
import CoreGraphics
let pid = Int(CommandLine.arguments[1])!
let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
let mine = windows.filter { ($0[kCGWindowOwnerPID as String] as? Int) == pid }
let area = { (w: [String: Any]) -> Double in
    let b = w[kCGWindowBounds as String] as! [String: Double]
    return b["Width"]! * b["Height"]!
}
if let biggest = mine.max(by: { area($0) < area($1) }), area(biggest) > 100_000 {
    print(biggest[kCGWindowNumber as String]!)
}
EOF

# Opens one screen in demo mode and captures its window. Fails if it never shows.
capture() {
  local screen=$1 window="" pid
  REVIEWPING_DEMO=$screen "$app" &
  pid=$!
  for _ in {1..20}; do
    sleep 0.5
    window=$(swift "$finder" "$pid" 2>/dev/null || true)
    [[ -n "$window" ]] && break
  done
  # Let the podium and chart finish drawing in.
  [[ -n "$window" ]] && sleep 2.5 && screencapture -o -x -l "$window" "$out/$screen.png"
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  [[ -n "$window" ]]
}

for screen in main pr-check leaderboard trend settings; do
  # The dropdown sometimes doesn't open on the first try, so try twice.
  if capture "$screen" || capture "$screen"; then
    echo "Saved $out/$screen.png"
  else
    echo "No window for $screen" >&2
  fi
done
