# Source this from the repository root to put the app's Flutter version on the PATH.
if ! command -v flutter >/dev/null; then
  if [ ! -x .flutter/bin/flutter ]; then
    curl -fsSL "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_$(cat .flutter-version)-stable.tar.xz" | tar xJ
    mv flutter .flutter
  fi
  git config --global --add safe.directory "$PWD/.flutter"
  export PATH="$PWD/.flutter/bin:$PATH"
fi
