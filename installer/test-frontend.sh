#!/usr/bin/env bash
# install.sh 前端分派回归：默认 Loom、--gum 回退、--loom 兼容 no-op、
# --config 直连后端、旧 ref 缺二进制自动回退、--dry-run/未知参数拒绝。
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

# 原样抽取：从"# 前端选择"到最后一行 exec tui.sh；跳过中间的 TTY 检查块
# （单测分派逻辑，不测 TTY 探测）。
{
  printf '#!/usr/bin/env bash\nset -Eeuo pipefail\n'
  printf 'die() { printf "error: %%s\\n" "$*" >&2; exit 1; }\n'
  # shellcheck disable=SC2016  # awk 程序里的 $0 不是 shell 展开
  awk '
    index($0,"# 前端选择"){f=1}
    f && index($0,"# 无人值守模式"){skip=1}
    skip && /^  esac$/{skip=0; next}
    skip{next}
    f{print}
    f && index($0,"installer/tui.sh \"${args[@]}\""){exit}
  ' "$BOOTSTRAP"
} > "$TMP/case.sh"
chmod +x "$TMP/case.sh"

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
check "--gum falls back"           "$L" "installer/tui.sh" 0 --gum
check "--loom compat no-op"        "$L" "installer/bin/loom" 0 --loom
check "--config -> backend"        "$L" "installer/backend.sh --config f.json" 0 --config f.json
check "--gum --config -> backend"  "$L" "installer/backend.sh --config f.json" 0 --gum --config f.json
check "--loom --config -> backend" "$L" "installer/backend.sh --config f.json" 0 --loom --config f.json
check "--dry-run rejected (Loom)"  "$L" "--gum --dry-run" 1 --dry-run
check "unknown arg rejected"       "$L" "unknown argument: --bogus" 1 --bogus
check "missing binary -> gum"      "$G" "installer/tui.sh" 0
check "--gum --dry-run passthrough" "$L" "installer/tui.sh --dry-run" 0 --gum --dry-run

note=$(SRC="$L" REF=testref bash "$TMP/case.sh" --loom 2>&1 >/dev/null) || true
if printf '%s' "$note" | grep -qF "no-op"; then ok; else fail "--loom note on stderr: $note"; fi
warn=$(SRC="$G" REF=oldref bash "$TMP/case.sh" 2>&1 >/dev/null) || true
if printf '%s' "$warn" | grep -qF "falling back to gum"; then ok; else fail "fallback warning on stderr: $warn"; fi

printf 'test-frontend: %s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ] || exit 1
