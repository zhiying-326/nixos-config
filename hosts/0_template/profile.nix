# 安装配置档（静态导入）。Loom 安装时按 profile 答案重写本文件：
#   desktop  -> ../../profiles/desktop.nix
#   headless -> ../../profiles/headless.nix
# 若安装时选择虚拟化，还会追加 ../../profiles/virtualisation.nix。
# 模板默认 desktop；不依赖 config，避免 imports 求值递归。
{ ... }:
{
  imports = [ ../../profiles/desktop.nix ];
}
