#!/usr/bin/env bash
# CI fixture: evaluate a generated hosts/<hostname> configuration without
# real hardware or disks. Creates a temporary path flake, writes a synthetic
# nixos-facter report and generated-style settings, then evaluates all
# encrypt × mesh combinations. Run from the repo root or any cwd.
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
  "$REPO_ROOT/hosts/installer/default.nix" \
  "$REPO_ROOT/hosts/installer/hardware.nix" \
  "$REPO_ROOT/hosts/installer/disk.nix" \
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

for encrypt in true false; do
  for mesh in true false; do
    mesh_line=""
    easytier_line=""
    if [ "$mesh" = "true" ]; then
      mesh_line='    meshIpv4 = "10.126.126.250/24";'
      easytier_line='  services.easytier.instances.main.settings.ipv4 = "10.126.126.250/24";'
    fi

    cat >"$REPO/hosts/$HOST/settings.nix" <<EOF
{ lib, ... }:
{
  imports = lib.optional $mesh ../../profiles/mesh.nix;

  networking.hostName = "$HOST";

  installer = {
    disk = "/dev/disk/by-id/nvme-CI_FIXTURE";
    encrypt = $encrypt;
    mesh = $mesh;
$mesh_line
  };

$easytier_line
}
EOF

    printf '==> encrypt=%s mesh=%s\n' "$encrypt" "$mesh"
    nix eval --raw "$REPO#nixosConfigurations.$HOST.config.system.build.toplevel.drvPath" >/dev/null

    flakeref=$(nix eval --raw "$REPO#nixosConfigurations.$HOST.config.home-manager.users.wzy.home.sessionVariables.NH_FLAKE")
    if [ "$flakeref" != "/etc/nixos#$HOST" ]; then
      printf 'error: unexpected NH_FLAKE for %s: %s\n' "$HOST" "$flakeref" >&2
      exit 1
    fi
  done
done

printf 'installer fixture: all combinations evaluated\n'
