#!/usr/bin/env bash
# backend.sh 查询协议回归：plan v1.4 步骤计划，以及 Rust backend
# （installer/bin/loom）与 bash 实现的 list-disks/preflight/validate 对拍。
# 不需要 root/live；preflight 的 network 结果依赖网络，不参与对拍。
set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
BACKEND="$SCRIPT_DIR/backend.sh"
RUST_BIN="$SCRIPT_DIR/bin/loom"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

if [ ! -x "$RUST_BIN" ]; then
  echo "missing bundled binary: $RUST_BIN (run installer/update-loom.sh)" >&2
  exit 1
fi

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

# ---- Rust backend 与 bash 实现对拍（迁移期间防止语义漂移）----
# 同一台机器、同一环境，两边应选出相同的盘；jq -S 规范化字段顺序。
check "list-disks rust==bash" \
  "$(INSTALLER_RUST_BACKEND=0 "$BACKEND" list-disks --json | jq -S -c .)" \
  "$("$RUST_BIN" backend list-disks --json | jq -S -c .)"

# network 实际联网，ok/detail 不稳定；只对该检查剥离这两个字段。
preflight_norm='[.checks[] | {id, label, fatal}
  + (if .id == "network" then {} else {ok, detail} end)]'
check "preflight rust==bash" \
  "$(INSTALLER_RUST_BACKEND=0 "$BACKEND" preflight --json | jq -S -c "$preflight_norm")" \
  "$("$RUST_BIN" backend preflight --json | jq -S -c "$preflight_norm")"

# validate：字段级错误和顺序应与 bash 完全一致（磁盘检查读同一台机器）。
echo '{}' >"$TMP/v-empty.json"
echo '{"hostname":"1bad","encrypt":"yes","mesh":"maybe"}' >"$TMP/v-fields.json"
echo '{"disk":"/dev/null"}' >"$TMP/v-path.json"
echo '{"disk":"/dev/disk/by-id/nonexistent"}' >"$TMP/v-missing.json"
echo '{"mesh":true}' >"$TMP/v-mesh.json"
echo '{"mesh":true,"meshIpv4":"10.0.0.0/24","ageKey":"/tmp/no-such-age-key"}' \
  >"$TMP/v-mesh-bad.json"
echo '[]' >"$TMP/v-array.json"
echo 'not json' >"$TMP/v-not-json.json"
for f in empty fields path missing mesh mesh-bad array not-json no-such-file; do
  check "validate $f rust==bash" \
    "$(INSTALLER_RUST_BACKEND=0 "$BACKEND" validate --config "$TMP/v-$f.json" | jq -S -c .)" \
    "$("$RUST_BIN" backend validate --config "$TMP/v-$f.json" | jq -S -c .)"
done

printf 'test-backend: %s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ] || exit 1
