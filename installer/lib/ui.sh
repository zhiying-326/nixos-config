# shellcheck shell=bash
# gum 交互助手（TUI 与后端共用）。所有密码只经 gum --password 收集到 shell 变量。

gum_require() {
  command -v gum >/dev/null 2>&1 || die "缺少 gum；请在 nix develop .#installer 环境里运行"
}

# $1 提示语  $2 默认值 yes/no；输出 true/false
ask_yes_no() {
  if gum confirm --default="$2" "$1"; then
    printf 'true'
  else
    printf 'false'
  fi
}

# 输入两次密码，非空且一致才返回；Ctrl-C 取消。
prompt_secret_twice() {
  local label=$1 p1 p2
  while :; do
    p1=$(gum input --password --placeholder "$label") || die "已取消"
    p2=$(gum input --password --placeholder "再次输入：$label") || die "已取消"
    if [ -z "$p1" ]; then
      warn "密码不能为空"
      continue
    fi
    if [ "$p1" = "$p2" ]; then
      printf '%s' "$p1"
      return 0
    fi
    warn "两次输入不一致，请重试"
  done
}

# $1 提示  $2 默认值
prompt_text() {
  gum input --value "$2" --placeholder "$1" || die "已取消"
}
