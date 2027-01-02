#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat >&2 <<'EOF'
Usage:
  scripts/validate.sh plist [files...]
  scripts/validate.sh semver <version>
  scripts/validate.sh bundle [--universal] [app_path]
  scripts/validate.sh format [paths...]
EOF
}

validate_plist() {
  if [[ $# -eq 0 ]]; then
    set -- "Resources/Info.plist" "Resources/Keyloo.entitlements"
  fi

  if [[ "$(uname -s)" == "Darwin" ]] && command -v plutil >/dev/null 2>&1; then
    local file
    for file in "$@"; do
      plutil -lint "$file"
    done
  else
    echo "Notice: plutil not available (non-macOS); skipping macOS-only plutil and validating plists with python3 plistlib."
    python3 -c 'import plistlib, sys
for path in sys.argv[1:]:
    with open(path, "rb") as f:
        plistlib.load(f)
    print(f"OK: {path}")' "$@"
  fi
}

validate_semver() {
  if [[ $# -ne 1 ]]; then
    echo "Error: semver requires exactly one version argument" >&2
    usage
    exit 1
  fi

  local raw="$1"
  local normalized="${raw#v}"
  if [[ ! "$normalized" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?$ ]]; then
    echo "Error: invalid semantic version: $raw" >&2
    exit 1
  fi

  printf '%s\n' "$normalized"
}

validate_bundle() {
  local require_universal=0
  if [[ "${BUILD_UNIVERSAL:-0}" == "1" ]]; then
    require_universal=1
  fi

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --universal)
        require_universal=1
        shift
        ;;
      -*)
        echo "Error: unknown option for bundle: $1" >&2
        usage
        exit 1
        ;;
      *)
        break
        ;;
    esac
  done

  if [[ $# -gt 1 ]]; then
    echo "Error: bundle accepts at most one app path argument" >&2
    usage
    exit 1
  fi

  local app_path="${1:-.build/Keyloo.app}"

  codesign --verify --deep --strict "$app_path"

  local codesign_info
  codesign_info="$(codesign -dvv "$app_path" 2>&1)"
  if ! grep -Eq 'flags=.*runtime' <<< "$codesign_info"; then
    echo "Error: Hardened Runtime flag missing from signed bundle $app_path" >&2
    exit 1
  fi

  local entitlements
  entitlements="$(codesign -d --entitlements - "$app_path" 2>/dev/null)"
  if ! grep -Fq 'com.apple.security.automation.apple-events' <<< "$entitlements"; then
    echo "Error: com.apple.security.automation.apple-events entitlement missing from signed bundle $app_path" >&2
    exit 1
  fi

  if [[ ! -f "$app_path/Contents/Resources/Keyloo.sdef" ]]; then
    echo "Error: Contents/Resources/Keyloo.sdef missing from bundle $app_path" >&2
    exit 1
  fi

  if [[ ! -d "$app_path/Contents/Resources/Metadata.appintents" ]]; then
    echo "Error: Contents/Resources/Metadata.appintents missing from bundle $app_path" >&2
    exit 1
  fi

  if [[ "$require_universal" -eq 1 ]]; then
    local app_name
    app_name="$(basename "$app_path" .app)"
    local bin_path="$app_path/Contents/MacOS/$app_name"
    if [[ ! -x "$bin_path" ]]; then
      echo "Error: executable not found in bundle at $bin_path" >&2
      exit 1
    fi

    local archs
    archs="$(lipo -archs "$bin_path")"
    if [[ " $archs " != *" arm64 "* || " $archs " != *" x86_64 "* ]]; then
      echo "Error: universal bundle $app_path must contain both arm64 and x86_64 slices (found: $archs)" >&2
      exit 1
    fi
  fi
}

validate_format() {
  if [[ $# -eq 0 ]]; then
    set -- "Sources" "Tests" "scripts" "Package.swift"
  fi

  local failed=0
  local file
  while IFS= read -r -d '' file; do
    if ! swift format format --configuration .swift-format "$file" | diff -u "$file" -; then
      failed=1
    fi
  done < <(find "$@" -name '*.swift' -print0)

  if [[ "$failed" -ne 0 ]]; then
    echo "Error: Swift formatting differences detected. Run 'make format' to fix." >&2
    exit 1
  fi
}

main() {
  if [[ $# -lt 1 ]]; then
    usage
    exit 1
  fi

  local subcommand="$1"
  shift

  case "$subcommand" in
    plist)
      validate_plist "$@"
      ;;
    semver)
      validate_semver "$@"
      ;;
    bundle)
      validate_bundle "$@"
      ;;
    format)
      validate_format "$@"
      ;;
    *)
      echo "Error: unknown subcommand: $subcommand" >&2
      usage
      exit 1
      ;;
  esac
}

main "$@"
