{
  config,
  lib,
  ...
}:
lib.mkIf config.installer.mesh {
  # mesh 专用 secret：随 profiles/mesh.nix 导入并由 installer.mesh 控制。
  # 不使用 mesh 的主机不声明、也不解密这两份文件。
  # mesh 身份与通用身份分离：基础 keys.txt 不再是这两份密文的接收者，
  # 只有本模块把 mesh-keys.txt 加入 identityPaths（agenix 合并列表）。
  age = {
    identityPaths = [ "/var/lib/age/mesh-keys.txt" ];
    secrets = {
      # mihomo 配置含订阅 token；systemd 以 root 身份通过 LoadCredential 读取，
      # mihomo 的 DynamicUser 不需要直接访问该文件。
      mihomo-config = {
        file = ../secrets/mihomo-config.yaml.age;
        mode = "0400";
      };

      # EasyTier 网络名/密码；systemd 以 root 读取 EnvironmentFile。
      easytier-network = {
        file = ../secrets/easytier-network.env.age;
        mode = "0400";
      };
    };
  };
}
