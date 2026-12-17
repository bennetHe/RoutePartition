#!/usr/bin/env bash
# Shared helpers for CI scripts (macOS runners).
set -euo pipefail

script_dir() {
  cd "$(dirname "${BASH_SOURCE[0]}")" && pwd
}

project_version() {
  awk -F: '/^[[:space:]]*MARKETING_VERSION:/ { gsub(/[" ]/, "", $2); print $2; exit }' project.yml
}

resolve_version() {
  if [[ -n "${VERSION:-}" ]]; then
    printf '%s\n' "$VERSION"
    return 0
  fi
  if [[ "${GITHUB_REF_TYPE:-}" == "tag" && -n "${GITHUB_REF_NAME:-}" ]]; then
    printf '%s\n' "${GITHUB_REF_NAME#v}"
    return 0
  fi
  project_version
}

ensure_xcodegen() {
  if ! command -v xcodegen >/dev/null 2>&1; then
    echo "xcodegen not found. Install it with: brew install xcodegen" >&2
    exit 1
  fi
}
