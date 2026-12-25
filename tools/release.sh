#!/usr/bin/env bash
set -euo pipefail

# One-command release helper for One VPN (iOS TestFlight + Android GitHub Release).
# Runs preflight guardrails, checks GitHub Actions secrets, optionally bumps versions,
# pushes to origin/main, and triggers the free GitHub-hosted release workflows.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT"

DEFAULT_REPO="ismailahmedmv/one-vpn"

usage() {
  cat <<'EOF'
Usage:
  ./tools/release.sh ios [--bump X.Y.Z] [--build N] [--watch] [--allow-dirty]
  ./tools/release.sh android [--tag vX.Y.Z] [--bump X.Y.Z] [--build N] [--watch] [--allow-dirty]
  ./tools/release.sh all [--tag vX.Y.Z] [--bump X.Y.Z] [--build N] [--watch] [--allow-dirty]
  ./tools/release.sh status
  ./tools/release.sh --help

Options:
  --bump X.Y.Z     Update version across iOS, Android, macOS, and browser extension,
                   re-run guardrails, commit ("Release vX.Y.Z"), and push to origin/main.
  --build N        Optional explicit build number / versionCode (used with --bump).
  --tag vX.Y.Z     GitHub Release tag for Android (defaults to v<bump> or v1.0.0-beta.1).
  --watch          Wait for dispatched workflow run(s) with `gh run watch --exit-status`.
  --allow-dirty    Skip clean working tree check (use when testing locally without --bump).
EOF
}

resolve_repo() {
  local remote_url
  remote_url="$(git remote get-url origin 2>/dev/null || true)"
  if [[ "$remote_url" =~ github\.com[:/]([^/]+/[^/.]+)(\.git)?$ ]]; then
    echo "${BASH_REMATCH[1]}"
  else
    echo "$DEFAULT_REPO"
  fi
}

require_gh_auth() {
  if ! command -v gh >/dev/null 2>&1; then
    echo "error: GitHub CLI (gh) is not installed." >&2
    exit 1
  fi
  if ! gh auth status >/dev/null 2>&1; then
    echo "error: gh CLI is not authenticated. Run 'gh auth login' first." >&2
    exit 1
  fi
}

check_secrets() {
  local repo="$1"
  shift
  local existing
  existing="$(gh secret list --repo "$repo" --json name --jq '.[].name')"
  local missing=()
  for name in "$@"; do
    if ! printf '%s\n' "$existing" | grep -qx "$name"; then
      missing+=("$name")
    fi
  done
  if [ "${#missing[@]}" -gt 0 ]; then
    echo "error: missing required GitHub Actions secret(s) on $repo: ${missing[*]}" >&2
    exit 1
  fi
}

dispatch_and_optionally_watch() {
  local repo="$1"
  local workflow="$2"
  local watch="$3"
  shift 3

  local before_id
  before_id="$(gh run list --repo "$repo" --workflow "$workflow" --limit 1 --json databaseId --jq '.[0].databaseId // ""')"

  echo "Dispatching $workflow on $repo..."
  gh workflow run "$workflow" --repo "$repo" "$@"

  local run_id=""
  local run_url=""
  for _ in 1 2 3 4 5 6; do
    sleep 2
    local latest
    latest="$(gh run list --repo "$repo" --workflow "$workflow" --limit 1 --json databaseId,url --jq '[.[0].databaseId, .[0].url] | @tsv' 2>/dev/null || true)"
    if [ -n "$latest" ]; then
      run_id="$(printf '%s' "$latest" | cut -f1)"
      run_url="$(printf '%s' "$latest" | cut -f2)"
      if [ "$run_id" != "$before_id" ]; then
        break
      fi
    fi
  done

  if [ -n "$run_url" ]; then
    echo "  Run URL: $run_url"
  else
    echo "  Run dispatched. Check: gh run list --repo $repo --workflow $workflow --limit 3"
  fi

  if [ "$watch" = "true" ] && [ -n "$run_id" ]; then
    gh run watch "$run_id" --repo "$repo" --exit-status
  fi
}

if [ $# -lt 1 ]; then
  usage >&2
  exit 2
fi

COMMAND="$1"
shift

case "$COMMAND" in
  -h|--help|help)
    usage
    exit 0
    ;;
  status)
    require_gh_auth
    REPO="$(resolve_repo)"
    echo "Repository: $REPO"
    echo
    echo "=== Recent TestFlight Release runs ==="
    gh run list --repo "$REPO" --workflow testflight.yml --limit 5
    echo
    echo "=== Recent Android Release runs ==="
    gh run list --repo "$REPO" --workflow android-release.yml --limit 5
    echo
    echo "=== Recent GitHub Releases ==="
    gh release list --repo "$REPO" --limit 5 || true
    exit 0
    ;;
  ios|android|all)
    ;;
  *)
    echo "error: unknown command '$COMMAND'" >&2
    usage >&2
    exit 2
    ;;
esac

BUMP_VERSION=""
BUILD_NUMBER=""
RELEASE_TAG=""
WATCH="false"
ALLOW_DIRTY="false"

while [ $# -gt 0 ]; do
  case "$1" in
    --bump)
      BUMP_VERSION="${2:-}"
      shift 2
      ;;
    --build)
      BUILD_NUMBER="${2:-}"
      shift 2
      ;;
    --tag)
      RELEASE_TAG="${2:-}"
      shift 2
      ;;
    --watch)
      WATCH="true"
      shift
      ;;
    --allow-dirty)
      ALLOW_DIRTY="true"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "error: unknown option '$1'" >&2
      usage >&2
      exit 2
      ;;
  esac
done

require_gh_auth
REPO="$(resolve_repo)"

if [ "$ALLOW_DIRTY" != "true" ] && [ -n "$(git status --porcelain)" ]; then
  echo "error: working tree is not clean. Commit/stash changes or pass --allow-dirty." >&2
  git status --short >&2
  exit 1
fi

echo "Running preflight checks..."
python3 tools/build_routing_lists.py --check
python3 tools/check_guardrails.py

if [ -n "$BUMP_VERSION" ]; then
  bump_args=(--version "$BUMP_VERSION")
  if [ -n "$BUILD_NUMBER" ]; then
    bump_args+=(--build "$BUILD_NUMBER")
  fi
  python3 tools/bump_version.py "${bump_args[@]}"
  python3 tools/check_guardrails.py

  git add ios/project.yml android/app/build.gradle.kts extensions/browser/manifest.json
  if [ -f macos/OneVPNMac.xcodeproj/project.pbxproj ]; then
    git add macos/OneVPNMac.xcodeproj/project.pbxproj
  fi
  git commit -m "Release v${BUMP_VERSION}"
  git push origin main
fi

if [ -z "$RELEASE_TAG" ]; then
  if [ -n "$BUMP_VERSION" ]; then
    RELEASE_TAG="v${BUMP_VERSION}"
  else
    RELEASE_TAG="v1.0.0-beta.1"
  fi
fi

IOS_SECRETS=(
  APPLE_TEAM_ID
  APP_STORE_CONNECT_KEY_ID
  APP_STORE_CONNECT_ISSUER_ID
  APP_STORE_CONNECT_PRIVATE_KEY
)

ANDROID_SECRETS=(
  ANDROID_KEYSTORE_BASE64
  ANDROID_KEYSTORE_PASSWORD
  ANDROID_KEY_ALIAS
  ANDROID_KEY_PASSWORD
)

if [ "$COMMAND" = "ios" ] || [ "$COMMAND" = "all" ]; then
  echo "Checking iOS TestFlight secrets..."
  check_secrets "$REPO" "${IOS_SECRETS[@]}"
fi

if [ "$COMMAND" = "android" ] || [ "$COMMAND" = "all" ]; then
  echo "Checking Android Release secrets..."
  check_secrets "$REPO" "${ANDROID_SECRETS[@]}"
fi

if [ "$COMMAND" = "ios" ] || [ "$COMMAND" = "all" ]; then
  dispatch_and_optionally_watch "$REPO" "testflight.yml" "$WATCH"
fi

if [ "$COMMAND" = "android" ] || [ "$COMMAND" = "all" ]; then
  dispatch_and_optionally_watch "$REPO" "android-release.yml" "$WATCH" -f "release_tag=$RELEASE_TAG"
fi

echo "Done."
