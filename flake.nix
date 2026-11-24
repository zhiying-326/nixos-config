{
  description = "Generic NixOS configuration aligned with the Arch setup (niri + Dux Shell)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      home-manager,
      ...
    }:
    let
      system = "x86_64-linux";

      # 通用主机构造器：共享模块 + home-manager。
      # 加新机器：nixos-generate-config 生成 hosts/<name>/hardware.nix，
      # default.nix 写 stateVersion，再在下面加一个 mkHost 条目。
      mkHost =
        {
          hostname,
          extraModules ? [ ],
        }:
        nixpkgs.lib.nixosSystem {
          inherit system;
          modules = [
            home-manager.nixosModules.home-manager
            {
              networking.hostName = hostname;

              # `nix shell nixpkgs#...` / `nix-shell -p` 与系统锁定的 nixpkgs 一致
              nix.registry.nixpkgs.flake = nixpkgs;
              nix.nixPath = [ "nixpkgs=flake:nixpkgs" ];

              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.backupFileExtension = "hm-backup";
              home-manager.users.wzy = import ./home/wzy;
            }
            ./modules/system.nix
            ./modules/desktop.nix
            ./modules/mihomo.nix
            ./modules/easytier.nix
            ./modules/packages.nix
            ./modules/virtualisation.nix
          ]
          ++ extraModules;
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

      # nix flake check --no-build 覆盖两台机器的完整 eval
      checks.${system} = {
        wujie14 = self.nixosConfigurations.wujie14.config.system.build.toplevel;
        vm = self.nixosConfigurations.vm.config.system.build.toplevel;
      };
    };
}
