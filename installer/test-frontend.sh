#!/usr/bin/env bash
# install.sh 前端分派回归：Loom 唯一交互前端、--gum 已移除报错、--loom 兼容
# no-op、--config 直连后端、缺二进制报错、--dry-run/未知参数拒绝。
# 不需要 root/网络/nix：原样抽出 install.sh 的"前端解析 + 分派"块（跳过
# TTY 检查），用假 nix 打印将被 exec 的命令。
# 运行：bash installer/test-frontend.sh
# shellcheck source-path=SCRIPTDIR
set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
BOOTSTRAP="$SCRIPT_DIR/../install.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/bin" "$TMP/src-with/installer/bin" "$TMP/src-without"
cat > "$TMP/bin/nix" <<'EOF'
#!/usr/bin/env bash
printf 'NIX %s\n' "$*"
EOF
chmod +x "$TMP/bin/nix"
touch "$TMP/src-with/installer/bin/loom"
chmod +x "$TMP/src-with/installer/bin/loom"
export PATH="$TMP/bin:$PATH" TERM=xterm

# 原样抽取：从"# 前端"注释到 exec loom 行；跳过中间的 TTY 检查块
# （单测分派逻辑，不测 TTY 探测）。
{
  printf '#!/usr/bin/env bash\nset -Eeuo pipefail\n'
  printf 'die() { printf "error: %%s\\n" "$*" >&2; exit 1; }\n'
  # shellcheck disable=SC2016  # awk 程序里的 $0 不是 shell 展开
  awk '
    index($0,"# 前端："){f=1}
    f && index($0,"# 无人值守模式"){skip=1}
    skip && /^  esac$/{skip=0; next}
    skip{next}
    f{print}
    f && index($0,"installer/bin/loom --backend ./installer/backend.sh"){exit}
  ' "$BOOTSTRAP"
} > "$TMP/case.sh"
chmod +x "$TMP/case.sh"
# 抽取自检：注释/结构变更导致抽错区域时立刻报错，不静默跑假用例。
if ! grep -q '前端：' "$TMP/case.sh" || ! grep -q 'installer/bin/loom --backend' "$TMP/case.sh"; then
  printf 'test-frontend: extraction from install.sh failed (markers changed?)\n' >&2
  exit 1
fi

PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n' "$*" >&2; }
check() { # label src expected_substring expected_exit args...
  local label=$1 src=$2 want=$3 wantexit=$4; shift 4
  local out rc
  if out=$(SRC="$src" REF=testref bash "$TMP/case.sh" "$@" 2>&1); then rc=0; else rc=$?; fi
  if [ "$rc" = "$wantexit" ] && printf '%s' "$out" | grep -qF -- "$want"; then
    ok
  else
    fail "$label: rc=$rc (want $wantexit), want substring [$want], got: $out"
  fi
}

L="$TMP/src-with"; G="$TMP/src-without"
check "default is Loom"            "$L" "installer/bin/loom --backend ./installer/backend.sh" 0
check "--gum removed (errors)"     "$L" "gum frontend has been removed" 1 --gum
check "--loom compat no-op"        "$L" "installer/bin/loom" 0 --loom
check "--config -> backend"        "$L" "installer/backend.sh --config f.json" 0 --config f.json
check "--loom --config -> backend" "$L" "installer/backend.sh --config f.json" 0 --loom --config f.json
check "--dry-run rejected (Loom)"  "$L" "press 'd' on Loom's confirm screen" 1 --dry-run
check "unknown arg rejected"       "$L" "unknown argument: --bogus" 1 --bogus
check "missing binary errors"      "$G" "missing in ref testref" 1

note=$(SRC="$L" REF=testref bash "$TMP/case.sh" --loom 2>&1 >/dev/null) || true
if printf '%s' "$note" | grep -qF "no-op"; then ok; else fail "--loom note on stderr: $note"; fi

printf 'test-frontend: %s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ] || exit 1
