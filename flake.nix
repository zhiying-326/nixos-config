{
  description = "Generic NixOS configuration aligned with the Arch setup (niri + Dux Shell)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, home-manager, ... }:
    let
      system = "x86_64-linux";

      # 通用主机构造器：共享系统模块 + home-manager 用户层。
      # 机器专属的硬件 / 磁盘 / 引导放在 hosts/<name>/，加新机器只需：
      #   1. nixos-generate-config 生成 hosts/<name>/hardware.nix
      #   2. hosts/<name>/default.nix 写 stateVersion 和少量覆盖
      #   3. 在下面加一个 mkHost 条目
      mkHost = { hostname, extraModules ? [ ] }:
        nixpkgs.lib.nixosSystem {
          inherit system;
          modules = [
            home-manager.nixosModules.home-manager
            {
              networking.hostName = hostname;

              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.backupFileExtension = "hm-backup";
              home-manager.users.wzy = import ./home/wzy;
            }
            ./modules/system.nix
            ./modules/desktop.nix
            ./modules/mihomo.nix
            ./modules/packages.nix
            ./modules/virtualisation.nix
          ] ++ extraModules;
        };
    in
    {
      nixosConfigurations = {
        # 真机：MECHREVO 无界14，btrfs 子卷 + LUKS，systemd-boot
        wujie14 = mkHost {
          hostname = "wujie14";
          extraModules = [ ./hosts/wujie14 ];
        };

        # 测试 VM：BIOS + GRUB，ext4 根分区（UUID 绑定当前 VM）
        vm = mkHost {
          hostname = "nixos-vm";
          extraModules = [ ./hosts/vm ];
        };
      };

      # `nix build .#vm` 的快捷方式
      packages.${system}.vm = self.nixosConfigurations.vm.config.system.build.vm;

      formatter.${system} = nixpkgs.legacyPackages.${system}.nixfmt-rfc-style;
    };
}
