#!/usr/bin/env bash
set -euo pipefail

# Starts the "Release" workflow (.github/workflows/release-all.yml) on GitHub's free machines.
# All the work happens there; nothing is built, signed or changed on this computer.

REPO="ismailahmedmv/one-vpn"
WORKFLOW="release-all.yml"

usage() {
  cat <<'EOF'
Usage:
  ./tools/release.sh rehearse [X.Y.Z] [--only ios|android|desktop] [--branch NAME] [--watch]
  ./tools/release.sh testers  [X.Y.Z] [--only ios|android|desktop] [--watch]
  ./tools/release.sh status

  rehearse   Run every test and build. Signs, uploads and changes nothing.
  testers    Test, build, sign and send a new version to the testers.
  status     Show recent releases and release runs.

Without a version, the next small update is used (1.2.0 becomes 1.2.1).
EOF
}

die() {
  echo "error: $*" >&2
  exit 2
}

[ $# -ge 1 ] || { usage >&2; exit 2; }
COMMAND="$1"
shift

case "$COMMAND" in
  -h|--help|help) usage; exit 0 ;;
  rehearse) MODE="Rehearsal (uploads nothing)" ;;
  testers) MODE="Release to testers" ;;
  status) ;;
  *) usage >&2; die "unknown command '$COMMAND'" ;;
esac

VERSION=""
PLATFORMS="all"
BRANCH="main"
WATCH="false"
while [ $# -gt 0 ]; do
  case "$1" in
    --only)
      PLATFORMS="${2:-}"
      case "$PLATFORMS" in ios|android|desktop) ;; *) die "--only needs ios, android or desktop" ;; esac
      shift 2
      ;;
    --branch)
      BRANCH="${2:-}"
      [ -n "$BRANCH" ] || die "--branch needs a name"
      shift 2
      ;;
    --watch) WATCH="true"; shift ;;
    *)
      [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "'$1' is not an option or a version such as 1.3.0"
      VERSION="$1"
      shift
      ;;
  esac
done

if [ "$COMMAND" = "testers" ] && [ "$BRANCH" != "main" ]; then
  die "a release to testers can only start from main"
fi

command -v gh >/dev/null 2>&1 || die "GitHub CLI (gh) is not installed"

if [ "$COMMAND" = "status" ]; then
  echo "=== Release runs ==="
  gh run list --repo "$REPO" --workflow "$WORKFLOW" --limit 5
  echo
  echo "=== GitHub Releases ==="
  gh release list --repo "$REPO" --limit 5
  exit 0
fi

latest_run() {
  gh run list --repo "$REPO" --workflow "$WORKFLOW" --event workflow_dispatch --limit 1 \
    --json databaseId --jq '.[0].databaseId // ""'
}

BEFORE="$(latest_run)"
gh workflow run "$WORKFLOW" --repo "$REPO" --ref "$BRANCH" \
  -f "mode=$MODE" -f "version=$VERSION" -f "platforms=$PLATFORMS"

RUN_ID=""
for _ in $(seq 15); do
  sleep 2
  RUN_ID="$(latest_run)"
  [ "$RUN_ID" = "$BEFORE" ] || break
  RUN_ID=""
done

if [ -z "$RUN_ID" ]; then
  echo "Started. See https://github.com/$REPO/actions/workflows/$WORKFLOW"
  [ "$WATCH" = "false" ] || die "could not find the new run to watch"
  exit 0
fi

echo "Started: https://github.com/$REPO/actions/runs/$RUN_ID"
if [ "$WATCH" = "true" ]; then
  gh run watch "$RUN_ID" --repo "$REPO" --exit-status
fi
