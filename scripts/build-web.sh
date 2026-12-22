#!/usr/bin/env bash
# Builds the website. Hosting machines have no Flutter, so fetch the version the app uses.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(cat .flutter-version)
if ! command -v flutter >/dev/null; then
  if [ ! -x .flutter/bin/flutter ]; then
    curl -fsSL "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${version}-stable.tar.xz" | tar xJ
    mv flutter .flutter
  fi
  git config --global --add safe.directory "$PWD/.flutter"
  export PATH="$PWD/.flutter/bin:$PATH"
fi
cd app
flutter build web --release --no-web-resources-cdn --no-wasm-dry-run
