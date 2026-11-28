# shellcheck shell=bash
# gum 交互助手 + i18n。UI_LANG=en|zh，t() 按语言取串。
# 问题用 gum style 独立显示在输入框上方，而不是塞进输入框的 placeholder。
# 默认英文：live ISO 裸控制台无 CJK 字形，中文会渲染成方块。

UI_LANG="${UI_LANG:-en}"
t() {
  if [ "$UI_LANG" = zh ]; then printf '%s' "$2"; else printf '%s' "$1"; fi
}

gum_require() {
  command -v gum >/dev/null 2>&1 || die "missing gum; run inside 'nix develop .#installer'"
}

# 第一个问题：选语言。English 在前（光标默认停在第一项）。
choose_language() {
  local sel
  sel=$(gum choose --header "Language / 语言" "English" "Chinese (中文)") || die "cancelled"
  case "$sel" in
    Chinese*) UI_LANG=zh ;;
    *) UI_LANG=en ;;
  esac
}

# $1 提示语  $2 默认值 yes/no；输出 true/false。
# gum confirm 的退出码：0=Yes，1=No，其他（如 Ctrl-C=130）=取消/异常。
# 不能把取消也当成 No，否则取消 “启用 LUKS” 会静默变成不加密继续。
ask_yes_no() {
  local prompt=$1 default=$2 rc
  if gum confirm --default="$default" "$prompt"; then
    rc=0
  else
    rc=$?
  fi
  case "$rc" in
    0) printf 'true' ;;
    1) printf 'false' ;;
    *) die "$(t 'cancelled' '已取消')" ;;
  esac
}

# 问题用 gum input --header 独立渲染在输入框上方（同一帧，不会被重绘清掉）。
prompt_text() {
  local q=$1 def=$2
  gum input --header "$q" --value "$def" --placeholder "$(t 'Enter value' '输入值')" \
    || die "$(t 'cancelled' '已取消')"
}

# 问题作为 header + 两次密码输入。
prompt_secret_twice() {
  local label=$1 p1 p2
  while :; do
    p1=$(gum input --header "$label" --password --placeholder "$(t 'Password' '密码')") \
      || die "$(t 'cancelled' '已取消')"
    p2=$(gum input --header "$label ($(t 'repeat' '重复'))" --password --placeholder "$(t 'Repeat password' '重复密码')") \
      || die "$(t 'cancelled' '已取消')"
    if [ -z "$p1" ]; then
      warn "$(t 'Password must not be empty' '密码不能为空')"
      continue
    fi
    if [ "$p1" = "$p2" ]; then
      printf '%s' "$p1"
      return 0
    fi
    warn "$(t 'Passwords do not match, try again' '两次输入不一致，请重试')"
  done
}
