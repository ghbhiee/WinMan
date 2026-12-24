#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_dir="$(mktemp -d /tmp/winman-tests.XXXXXX)"
trap 'rm -rf "$test_dir"' EXIT

xcrun swiftc \
  "$project_dir/WinMan/ScreenGeometry.swift" \
  "$project_dir/WinMan/InteractionPolicy.swift" \
  "$project_dir/Tests/ScreenGeometryTests.swift" \
  "$project_dir/Tests/InteractionPolicyTests.swift" \
  -framework Cocoa \
  -o "$test_dir/ScreenGeometryTests"

"$test_dir/ScreenGeometryTests"

xcrun swiftc \
  -typecheck \
  -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
  -target arm64-apple-macos13.0 \
  -module-name WinMan \
  "$project_dir/WinMan/AppDelegate.swift" \
  "$project_dir/WinMan/ContentView.swift" \
  "$project_dir/WinMan/DockMonitor.swift" \
  "$project_dir/WinMan/PreviewPanel.swift" \
  "$project_dir/WinMan/WindowTracker.swift" \
  "$project_dir/WinMan/ScreenGeometry.swift" \
  "$project_dir/WinMan/Localization.swift" \
  "$project_dir/WinMan/OnboardingView.swift" \
  "$project_dir/WinMan/InteractionPolicy.swift" \
  "$project_dir/WinMan/AppDelegate+EventTap.swift" \
  "$project_dir/WinMan/AppDelegate+HoverPreview.swift" \
  "$project_dir/WinMan/AppDelegate+Help.swift" \
  "$project_dir/WinMan/WindowSwitcher.swift" \
  "$project_dir/WinMan/RemoteKeyboard.swift" \
  "$project_dir/WinMan/RemoteModifiers.swift" \
  "$project_dir/WinMan/RemoteDiagnostics.swift" \
  "$project_dir/WinMan/RemoteKeySymbol.swift" \
  "$project_dir/WinMan/RemoteMenu.swift" \
  "$project_dir/WinMan/WinTrace.swift" \
  "$project_dir/WinMan/SplitPolicy.swift" \
  "$project_dir/WinMan/WindowArrangement.swift" \
  "$project_dir/WinMan/DockGrouping.swift" \
  "$project_dir/WinMan/SplitDock.swift" \
  "$project_dir/WinMan/Updater.swift" \
  -framework Cocoa \
  -framework SwiftUI \
  -framework CoreGraphics \
  -framework ApplicationServices \
  -framework Combine \
  -framework ServiceManagement

echo "Swift type check passed"

xcrun swiftc \
  "$project_dir/WinMan/RemoteKeyboard.swift" \
  "$project_dir/WinMan/RemoteModifiers.swift" \
  "$project_dir/WinMan/RemoteDiagnostics.swift" \
  "$project_dir/WinMan/Localization.swift" \
  "$project_dir/WinMan/WinTrace.swift" \
  "$project_dir/Tests/RemoteKeyboardTests.swift" \
  -o "$test_dir/RemoteKeyboardTests"
"$test_dir/RemoteKeyboardTests"

xcrun swiftc "$project_dir/WinMan/SplitPolicy.swift" "$project_dir/Tests/SplitPolicyTests.swift" \
    -o "$test_dir/SplitPolicyTests"
"$test_dir/SplitPolicyTests"

xcrun swiftc -D ARRANGEMENT_GEOMETRY_ONLY "$project_dir/WinMan/WindowArrangement.swift" \
    "$project_dir/Tests/WindowArrangementTests.swift" -o "$test_dir/WindowArrangementTests"
"$test_dir/WindowArrangementTests"
