#!/usr/bin/env bash
# backend.sh plan --json 回归：协议 v1.4 步骤计划（mesh / dry-run 变体）。
# 不需要 root/live/网络。
set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
BACKEND="$SCRIPT_DIR/backend.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

echo '{"mesh":false}' >"$TMP/no-mesh.json"
echo '{"mesh":true}' >"$TMP/mesh.json"

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); }
fail() {
  FAIL=$((FAIL + 1))
  printf 'FAIL: %s\n' "$*" >&2
}
check() { # label expected actual
  if [ "$2" = "$3" ]; then ok; else fail "$1: want [$2], got [$3]"; fi
}

plan() { "$BACKEND" plan "$@" --json; }

check "protocol" "1.4" "$(plan | jq -r .protocol)"
check "dryRun default" "false" "$(plan | jq -r .dryRun)"
check "default step ids" \
  "preflight,validate,prepare,facter,eval,disko,target,install,passwords,export,cleanup" \
  "$(plan | jq -r '[.steps[].id] | join(",")')"
check "default weights" "1,1,2,4,10,6,1,66,1,4,3" \
  "$(plan | jq -r '[.steps[].weight] | join(",")')"
check "phases" "0.45,0.55" "$(plan | jq -r '[.phases.fetch, .phases.build] | join(",")')"
check "mesh adds agekey before install" \
  "preflight,validate,prepare,facter,eval,disko,target,agekey,install,passwords,export,cleanup" \
  "$(plan --config "$TMP/mesh.json" | jq -r '[.steps[].id] | join(",")')"
check "dry-run keeps first five" \
  "preflight,validate,prepare,facter,eval" \
  "$(plan --config "$TMP/mesh.json" --dry-run | jq -r '[.steps[].id] | join(",")')"
check "dry-run flag" "true" "$(plan --dry-run | jq -r .dryRun)"
check "bash fallback step ids" \
  "preflight,validate,prepare,facter,eval,disko,target,install,passwords,export,cleanup" \
  "$(INSTALLER_RUST_BACKEND=0 "$BACKEND" plan | jq -r '[.steps[].id] | join(",")')"

if plan --bogus >/dev/null 2>&1; then
  fail "unknown argument must fail"
else
  ok
fi
echo '[]' >"$TMP/not-object.json"
if plan --config "$TMP/not-object.json" >/dev/null 2>&1; then
  fail "non-object config must fail"
else
  ok
fi

printf 'test-plan: %s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ] || exit 1
