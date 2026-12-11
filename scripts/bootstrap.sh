#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

if command -v xcodegen >/dev/null 2>&1; then
  echo "==> Running xcodegen generate..."
  (cd "$ROOT_DIR" && xcodegen generate)
else
  echo "==> xcodegen not found. Install it with: brew install xcodegen"
  exit 1
fi

echo "==> Bootstrap complete. Open ABTV.xcodeproj in Xcode to build and run."
