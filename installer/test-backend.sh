#!/usr/bin/env bash
# Loom backend 协议回归：plan v1.5 步骤计划、list-disks/preflight 形状、
# validate 字段错误与顺序、install CLI 的显式确认保护。
# 不需要 root/live；preflight 的 network 结果不参与断言。
set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
LOOM="$SCRIPT_DIR/bin/loom"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

if [ ! -x "$LOOM" ]; then
  echo "missing bundled binary: $LOOM (run installer/update-loom.sh)" >&2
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
fails() { # label command...
  local label=$1
  shift
  if "$@" >/dev/null 2>&1; then fail "$label: expected non-zero exit"; else ok; fi
}

plan() { "$LOOM" plan "$@" --json; }

# ---- plan v1.5 ----
check "protocol" "1.5" "$(plan | jq -r .protocol)"
check "dryRun default" "false" "$(plan | jq -r .dryRun)"
check "default step ids" \
  "preflight,validate,prepare,facter,eval,disko,target,agekey,install,passwords,export,cleanup" \
  "$(plan | jq -r '[.steps[].id] | join(",")')"
check "default weights" "1,1,2,4,10,6,1,1,66,1,4,3" \
  "$(plan | jq -r '[.steps[].weight] | join(",")')"
check "phases" "0.45,0.55" "$(plan | jq -r '[.phases.fetch, .phases.build] | join(",")')"
check "mesh labels both age keys" "Copy age keys" \
  "$(plan --config "$TMP/mesh.json" | jq -r '.steps[] | select(.id=="agekey") | .label')"
check "dry-run keeps first five" \
  "preflight,validate,prepare,facter,eval" \
  "$(plan --config "$TMP/mesh.json" --dry-run | jq -r '[.steps[].id] | join(",")')"
check "dry-run flag" "true" "$(plan --dry-run | jq -r .dryRun)"

echo '[]' >"$TMP/not-object.json"
fails "plan unknown argument" plan --bogus
fails "plan non-object config" plan --config "$TMP/not-object.json"

# ---- list-disks 形状：数组、字段齐全、只给稳定路径 ----
disks=$("$LOOM" list-disks --json)
check "list-disks is an array" "true" "$(printf '%s' "$disks" | jq 'type == "array"')"
check "list-disks fields" "true" "$(printf '%s' "$disks" \
  | jq 'all(.[]; has("path") and has("size") and has("model") and has("serial") and has("tran"))')"
check "list-disks stable paths" "true" "$(printf '%s' "$disks" \
  | jq 'all(.[]; .path | startswith("/dev/disk/by-"))')"
fails "list-disks unknown argument" "$LOOM" list-disks --bogus

# ---- preflight 形状：固定顺序、字段齐全；失败不改变退出码 ----
pre=$("$LOOM" preflight --json)
check "preflight ids" \
  "root,arch,uefi,live,mnt,network,memory,tools" \
  "$(printf '%s' "$pre" | jq -r '[.checks[].id] | join(",")')"
check "preflight fields" "true" "$(printf '%s' "$pre" \
  | jq 'all(.checks[]; has("label") and has("ok") and has("detail") and has("fatal"))')"
check "preflight memory non-fatal" "false" \
  "$(printf '%s' "$pre" | jq -r '.checks[] | select(.id=="memory") | .fatal')"
pre_headless=$("$LOOM" preflight --json --profile headless)
check "headless preflight ids" \
  "root,arch,uefi,live,mnt,network,memory,tools" \
  "$(printf '%s' "$pre_headless" | jq -r '[.checks[].id] | join(",")')"
check "headless preflight fields" "true" "$(printf '%s' "$pre_headless" \
  | jq 'all(.checks[]; has("label") and has("ok") and has("detail") and has("fatal"))')"
fails "preflight invalid profile" "$LOOM" preflight --profile toaster
fails "preflight unknown argument" "$LOOM" preflight --bogus

# ---- validate：字段级错误和顺序 ----
echo '{}' >"$TMP/empty.json"
echo '{"hostname":"1bad","encrypt":"yes","mesh":"maybe"}' >"$TMP/fields.json"
echo '{"hostname":"1bad","encrypt":"yes","mesh":"maybe","virtualisation":"maybe"}' \
  >"$TMP/fields-virt.json"
echo '{"disk":"/dev/null"}' >"$TMP/path.json"
echo '{"disk":"/dev/disk/by-id/nonexistent"}' >"$TMP/missing.json"
echo '[]' >"$TMP/array.json"
echo 'not json' >"$TMP/not-json.json"
validate() { "$LOOM" validate --config "$1"; }

check "validate empty" \
  '{"errors":[{"field":"disk","msg":"no target disk selected"},{"field":"ageKey","msg":"every host needs the base age key (GitHub token)"}],"ok":false}' \
  "$(validate "$TMP/empty.json" | jq -S -c .)"
check "validate non-mesh still needs base age key" \
  "every host needs the base age key (GitHub token)" \
  "$(validate "$TMP/empty.json" | jq -r '.errors[] | select(.field=="ageKey") | .msg')"
check "validate field order" "hostname,encrypt,mesh,disk,ageKey" \
  "$(validate "$TMP/fields.json" | jq -r '[.errors[].field] | join(",")')"
check "validate hostname message" \
  "invalid hostname (start with a letter; letters, digits, hyphen)" \
  "$(validate "$TMP/fields.json" | jq -r '.errors[0].msg')"
check "validate encrypt message" "must be true/false" \
  "$(validate "$TMP/fields.json" | jq -r '.errors[1].msg')"
check "validate mesh message" "must be true/false" \
  "$(validate "$TMP/fields.json" | jq -r '.errors[2].msg')"
check "validate virtualisation field order" \
  "hostname,encrypt,mesh,virtualisation,disk,ageKey" \
  "$(validate "$TMP/fields-virt.json" | jq -r '[.errors[].field] | join(",")')"
check "validate virtualisation message" "must be true/false" \
  "$(validate "$TMP/fields-virt.json" | jq -r '.errors[] | select(.field=="virtualisation") | .msg')"
check "validate path message" \
  "target disk must use a /dev/disk/by-id/ or by-path/ path: /dev/null" \
  "$(validate "$TMP/path.json" | jq -r '.errors[0].msg')"
check "validate missing disk message" \
  "target disk does not exist or is not a block device: /dev/disk/by-id/nonexistent" \
  "$(validate "$TMP/missing.json" | jq -r '.errors[0].msg')"
check "validate array config" \
  '{"errors":[{"field":"config","msg":"cannot read config or not a JSON object"}],"ok":false}' \
  "$(validate "$TMP/array.json" | jq -S -c .)"
check "validate bad json" \
  '{"errors":[{"field":"config","msg":"cannot read config or not a JSON object"}],"ok":false}' \
  "$(validate "$TMP/not-json.json" | jq -S -c .)"
check "validate missing file" \
  '{"errors":[{"field":"config","msg":"cannot read config or not a JSON object"}],"ok":false}' \
  "$(validate "$TMP/no-such-file.json" | jq -S -c .)"
fails "validate needs config" "$LOOM" validate
fails "validate unknown argument" "$LOOM" validate --bogus

# ---- install CLI：没有 --yes-erase / confirm=ERASE 时拒绝清盘 ----
echo '{"disk":"/dev/disk/by-id/x","encrypt":false,"hostname":"vm","mesh":false}' \
  >"$TMP/no-confirm.json"
fails "install needs erase confirmation" "$LOOM" --config "$TMP/no-confirm.json"
fails "virtualisation rejects non-bool" "$LOOM" --virtualisation maybe
if "$LOOM" --virtualisation true --help | grep -q -- '--virtualisation'; then
  ok
else
  fail "install help does not mention --virtualisation"
fi

# ---- help 退出码 ----
for sub in list-disks preflight validate plan backend; do
  if "$LOOM" "$sub" --help >/dev/null 2>&1; then ok; else fail "$sub --help failed"; fi
done

printf 'test-backend: %s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ] || exit 1
