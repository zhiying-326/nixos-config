#!/usr/bin/env bash
# CI fixture: evaluate generated hosts/<hostname> configurations without
# real hardware or disks. Creates a temporary path flake, writes a synthetic
# nixos-facter report and generated-style settings, then evaluates all
# profile × encrypt × mesh combinations. Run from the repo root or any cwd.
set -Eeuo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd -- "$SCRIPT_DIR/.." && pwd)
HOST=ci-fixture
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

REPO="$TMP/repo"
mkdir -p "$REPO"
cp -a "$REPO_ROOT/." "$REPO/"
rm -rf "$REPO/.git" "$REPO/.direnv" "$REPO/result" "$REPO"/result-*

# 模拟安装器从模板生成的 hosts/<hostname>/。这是一个 path flake（无 .git），
# 所以 flake.nix 的自动发现能看到生成文件。
rm -rf "$REPO/hosts/$HOST"
mkdir -p "$REPO/hosts/$HOST"
cp -a \
  "$REPO_ROOT/hosts/0_template/default.nix" \
  "$REPO_ROOT/hosts/0_template/hardware.nix" \
  "$REPO_ROOT/hosts/0_template/disk.nix" \
  "$REPO_ROOT/hosts/0_template/profile.nix" \
  "$REPO/hosts/$HOST/"

cat >"$REPO/hosts/$HOST/hardware-report.json" <<'JSON'
{
  "system": "x86_64-linux",
  "virtualisation": "none",
  "uefi": { "supported": true },
  "hardware": {
    "cpu": [ { "vendor_name": "AuthenticAMD", "features": [ "svm" ] } ],
    "monitor": [ { "name": "CI fixture" } ]
  }
}
JSON

expect_bool() {
  local attr=$1 want=$2 got
  got=$(nix eval --json "$REPO#nixosConfigurations.$HOST.$attr")
  if [ "$got" != "$want" ]; then
    printf 'error: %s = %s, want %s (profile=%s)\n' "$attr" "$got" "$want" "$profile" >&2
    exit 1
  fi
}

for profile in desktop headless; do
  # 安装器按 profile 生成静态导入；headless 用独立 profile。
  if [ "$profile" = headless ]; then
    cat >"$REPO/hosts/$HOST/profile.nix" <<'EOF'
{ ... }:
{
  imports = [ ../../profiles/headless.nix ];
}
EOF
  else
    cp -a "$REPO_ROOT/hosts/0_template/profile.nix" "$REPO/hosts/$HOST/profile.nix"
  fi

  for encrypt in true false; do
    for mesh in true false; do
      mesh_import_line=""
      mesh_line=""
      if [ "$mesh" = "true" ]; then
        mesh_import_line=$'  imports = [ ../../profiles/mesh.nix ];\n\n'
        mesh_line=$'\n''    meshIpv4 = "10.0.0.250/24";'
      fi
      # 模拟安装期 workdir 的 settings.nix（含 luksKeyFile）；最终复制到
      # /mnt/etc/nixos 的版本会由 Loom 重新生成去掉该行。
      keyfile_line=""
      if [ "$encrypt" = "true" ]; then
        keyfile_line=$'\n    luksKeyFile = "/run/nixos-installer/luks.key";'
      fi

      cat >"$REPO/hosts/$HOST/settings.nix" <<EOF
{ ... }:
{
${mesh_import_line}  networking.hostName = "$HOST";

  installer = {
    disk = "/dev/disk/by-id/nvme-CI_FIXTURE";
    encrypt = $encrypt;
    profile = "$profile";
    mesh = $mesh;$mesh_line$keyfile_line
  };
}
EOF

      printf '==> profile=%s encrypt=%s mesh=%s\n' "$profile" "$encrypt" "$mesh"
      nix eval --raw "$REPO#nixosConfigurations.$HOST.config.system.build.toplevel.drvPath" >/dev/null

      # luksKeyFile 只能走 disko passwordFile（安装期开锁）；绝不能经 settings
      # 漏进 boot.initrd.luks.devices（最终系统里没有那个安装期路径）。
      if [ "$encrypt" = "true" ]; then
        got_pw=$(nix eval --json "$REPO#nixosConfigurations.$HOST.config.disko.devices.disk.main.content.partitions.root.content.passwordFile")
        want_pw='"/run/nixos-installer/luks.key"'
        if [ "$got_pw" != "$want_pw" ]; then
          printf 'error: expected disko passwordFile=%s, got %s\n' "$want_pw" "$got_pw" >&2
          exit 1
        fi
        got_kf=$(nix eval --json "$REPO#nixosConfigurations.$HOST.config.boot.initrd.luks.devices.cryptroot" \
          --apply 'd: d.keyFile or null')
        if [ "$got_kf" != "null" ]; then
          printf 'error: installer luksKeyFile leaked into boot.initrd.luks.devices.cryptroot\n' >&2
          exit 1
        fi
      fi

      # profile 必须真正控制系统层：desktop 启用桌面服务，headless 全部关闭。
      if [ "$profile" = desktop ]; then
        expect_bool config.programs.umbriel.enable true
        expect_bool config.services.displayManager.noctalia-greeter.enable true
        expect_bool config.services.pipewire.enable true
        expect_bool config.qt.enable true
        expect_bool config.services.gnome.gnome-keyring.enable true
      else
        expect_bool config.programs.umbriel.enable false
        expect_bool config.services.displayManager.noctalia-greeter.enable false
        expect_bool config.services.pipewire.enable false
        expect_bool config.qt.enable false
        expect_bool config.services.gnome.gnome-keyring.enable false
      fi

      # 虚拟化是可选能力（profiles/virtualisation.nix），不属于 desktop /
      # headless 默认组合；生成式 host 想跑 VM 需在 profile.nix 显式导入。
      expect_bool config.virtualisation.libvirtd.enable false
      expect_bool config.programs.virt-manager.enable false

      # 监控（Lantel）已暂时停用：模板不再导入 profiles/lantel*.nix，
      # 生成的 host 也不应有 lantel 相关 systemd 服务。
      if nix eval --json "$REPO#nixosConfigurations.$HOST.config.systemd.services" \
        --apply 's: builtins.attrNames s' | grep -q 'lantel'; then
        printf 'error: lantel services should not be declared anymore\n' >&2
        exit 1
      fi

      # secrets 分层：通用 GitHub token 所有 host 都有；mihomo/EasyTier
      # 只随 mesh profile 声明。
      want_secrets='{"easytier-network":false,"github-token":true,"mihomo-config":false}'
      if [ "$mesh" = true ]; then
        want_secrets='{"easytier-network":true,"github-token":true,"mihomo-config":true}'
      fi
      got_secrets=$(nix eval --json --apply \
        's: { "easytier-network" = s ? easytier-network; "github-token" = s ? github-token; "mihomo-config" = s ? mihomo-config; }' \
        "$REPO#nixosConfigurations.$HOST.config.age.secrets")
      if [ "$got_secrets" != "$want_secrets" ]; then
        printf 'error: unexpected secrets for mesh=%s: %s (want %s)\n' "$mesh" "$got_secrets" "$want_secrets" >&2
        exit 1
      fi

      # base key 所有 host 都有；mesh 主机额外追加 mesh key。
      want_paths='["/var/lib/age/keys.txt"]'
      if [ "$mesh" = true ]; then
        want_paths='["/var/lib/age/mesh-keys.txt","/var/lib/age/keys.txt"]'
      fi
      got_paths=$(nix eval --json "$REPO#nixosConfigurations.$HOST.config.age.identityPaths")
      if [ "$got_paths" != "$want_paths" ]; then
        printf 'error: unexpected identityPaths for mesh=%s: %s (want %s)\n' "$mesh" "$got_paths" "$want_paths" >&2
        exit 1
      fi

      # HM 桌面层同样按 profile 切换：ELECTRON_* 只由 home/wzy/desktop/default.nix 设置。
      hm_vars=$(nix eval --json "$REPO#nixosConfigurations.$HOST.config.home-manager.users.wzy.home.sessionVariables")
      if [ "$profile" = desktop ]; then
        if ! printf '%s' "$hm_vars" | grep -q 'ELECTRON_OZONE_PLATFORM_HINT'; then
          printf 'error: desktop HM layer not loaded\n' >&2
          exit 1
        fi
      elif printf '%s' "$hm_vars" | grep -q 'ELECTRON_OZONE_PLATFORM_HINT'; then
        printf 'error: headless HM layer unexpectedly loaded desktop config\n' >&2
        exit 1
      fi

      # AI 层（programs.herdr 模块 / pi 种子脚本）只随 desktop profile
      # 加载；headless 不安装这些工具，也不启用 gnome-keyring。
      # claude-code 已从配置移除，不再有 seedClaudeSettings。
      want_ai='{"herdr":false,"pi":false}'
      if [ "$profile" = desktop ]; then
        want_ai='{"herdr":true,"pi":true}'
      fi
      got_ai=$(nix eval --json --apply \
        'u: { herdr = u.programs.herdr.enable; pi = u.home.activation ? seedPiAuth; }' \
        "$REPO#nixosConfigurations.$HOST.config.home-manager.users.wzy")
      if [ "$got_ai" != "$want_ai" ]; then
        printf 'error: unexpected AI layer for %s: %s (want %s)\n' "$profile" "$got_ai" "$want_ai" >&2
        exit 1
      fi

      flakeref=$(nix eval --raw "$REPO#nixosConfigurations.$HOST.config.home-manager.users.wzy.home.sessionVariables.NH_FLAKE")
      if [ "$flakeref" != "/home/wzy/nixos-config#$HOST" ]; then
        printf 'error: unexpected NH_FLAKE for %s: %s\n' "$HOST" "$flakeref" >&2
        exit 1
      fi
    done
  done
done

# 可选 virtualisation profile：模板 disk.nix（导入 modules/disk-layout.nix）
# 按 libvirtd.enable 决定是否创建 @libvirt 子卷，上面的组合循环没有覆盖；
# 这里补一个 desktop + virtualisation 的 eval 检查（同时确认 @swap 低优先级
# swapfile 配置生效）。
cat >"$REPO/hosts/$HOST/profile.nix" <<'EOF'
{ ... }:
{
  imports = [
    ../../profiles/desktop.nix
    ../../profiles/virtualisation.nix
  ];
}
EOF

cat >"$REPO/hosts/$HOST/settings.nix" <<EOF
{ ... }:
{
  networking.hostName = "$HOST";

  installer = {
    disk = "/dev/disk/by-id/nvme-CI_FIXTURE";
    encrypt = true;
    profile = "desktop";
    mesh = false;
  };
}
EOF

printf '==> profile=desktop virtualisation=true\n'
nix eval --raw "$REPO#nixosConfigurations.$HOST.config.system.build.toplevel.drvPath" >/dev/null
expect_bool config.virtualisation.libvirtd.enable true
expect_bool config.programs.virt-manager.enable true

swap_count=$(nix eval --json "$REPO#nixosConfigurations.$HOST.config.swapDevices" --apply 's: builtins.length s')
if [ "$swap_count" != "1" ]; then
  printf 'error: expected one disk swapdevice from template, got %s\n' "$swap_count" >&2
  exit 1
fi
got_swap=$(nix eval --json "$REPO#nixosConfigurations.$HOST.config.swapDevices" --apply \
  's: map (x: { inherit (x) device priority size; }) s')
want_swap='[{"device":"/swap/swapfile","priority":10,"size":8192}]'
if [ "$got_swap" != "$want_swap" ]; then
  printf 'error: unexpected swapDevices: %s (want %s)\n' "$got_swap" "$want_swap" >&2
  exit 1
fi

printf 'installer fixture: all combinations evaluated\n'
