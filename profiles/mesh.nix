{ config, ... }:
{
  imports = [
    ../modules/mesh-secrets.nix
    ../modules/mihomo.nix
    ../modules/easytier.nix
  ];

  # 结构一致性：导入 mesh profile 必须与 settings.nix 的 installer.mesh 一致。
  assertions = [
    {
      assertion = config.installer.mesh;
      message = "profiles/mesh.nix 已导入，但 installer.mesh != true；请同步 hosts/<name>/profile.nix 与 settings.nix。";
    }
  ];
}
