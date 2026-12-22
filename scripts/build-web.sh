#!/usr/bin/env bash
# Builds the website. Hosting machines have no Flutter, so it is downloaded when missing.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/use-flutter.sh
cd app
flutter build web --release --no-web-resources-cdn --no-wasm-dry-run
