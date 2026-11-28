{
  description = "Generic NixOS configuration aligned with the Arch setup (niri + Dux Shell)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    agenix = {
      url = "github:ryantm/agenix/0.18.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    disko = {
      url = "github:nix-community/disko/v1.13.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      home-manager,
      agenix,
      disko,
      ...
    }:
    let
      system = "x86_64-linux";
      lib = nixpkgs.lib;

      # 交互式安装器的 host 只在安装目标副本里成立：settings.nix 与
      # hardware-report.json 由安装器现场生成（不提交）。主仓库缺少它们时
      # 不定义 installer，保证 `nix flake check` 始终可求值。
      installerFilesExist =
        builtins.pathExists ./hosts/installer/settings.nix
        && builtins.pathExists ./hosts/installer/hardware-report.json;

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
            agenix.nixosModules.default
            disko.nixosModules.disko
            {
              # mkDefault：installer host 的 settings.nix 会覆盖最终主机名。
              networking.hostName = lib.mkDefault hostname;

              # `nix shell nixpkgs#...` / `nix-shell -p` 与系统锁定的 nixpkgs 一致
              nix.registry.nixpkgs.flake = nixpkgs;
              nix.nixPath = [ "nixpkgs=flake:nixpkgs" ];

              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.backupFileExtension = "hm-backup";
              home-manager.users.wzy = import ./home/wzy;
            }
            ./modules/system.nix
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

        # libvirt 实验机：UEFI + systemd-boot + disko（/dev/vda），桌面/3D
        lab = mkHost {
          hostname = "nixos-lab";
          extraModules = [ ./hosts/lab ];
        };
      }
      // lib.optionalAttrs installerFilesExist {
        # 安装器目标机：磁盘/加密/mesh 全部来自现场生成的 settings.nix，
        # 硬件来自 nixos-facter 报告（nixpkgs 内置 hardware.facter 模块）。
        installer = mkHost {
          hostname = "installer";
          extraModules = [ ./hosts/installer ];
        };
      };

      # `nix build .#vm` 的快捷方式
      packages.${system}.vm = self.nixosConfigurations.vm.config.system.build.vm;

      formatter.${system} = nixpkgs.legacyPackages.${system}.nixfmt;

      # 仓库自带的编辑环境：nix develop 或 direnv 进目录自动加载。
      # 全部写成 pkgs.*：`disko` 同时是 flake input，裸写会被它遮蔽，
      # 导致 devShell 的 nativeBuildInputs 里出现非 derivation。
      devShells.${system} =
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          default = pkgs.mkShell {
            packages = [
              pkgs.nixd
              pkgs.nixfmt
              pkgs.statix
              pkgs.deadnix
              pkgs.nh
              pkgs.nix-output-monitor
              pkgs.age
              pkgs.nixos-anywhere
              pkgs.disko
              pkgs.shellcheck
              agenix.packages.${system}.default
            ];
          };

          # 安装器运行环境：官方 live ISO 上 `nix develop .#installer`。
          installer = pkgs.mkShell {
            packages = [
              pkgs.gum
              pkgs.disko
              pkgs.nixos-facter
              pkgs.nixos-install-tools
              pkgs.age
              pkgs.git
              pkgs.jq
              pkgs.curl
              pkgs.util-linux
              pkgs.cryptsetup
              pkgs.btrfs-progs
              pkgs.parted
              pkgs.gptfdisk
              pkgs.dosfstools
              pkgs.shellcheck
            ];
          };
        };

      # nix flake check --no-build 覆盖三台机器的完整 eval
      checks.${system} = {
        wujie14 = self.nixosConfigurations.wujie14.config.system.build.toplevel;
        vm = self.nixosConfigurations.vm.config.system.build.toplevel;
        lab = self.nixosConfigurations.lab.config.system.build.toplevel;
      }
      // lib.optionalAttrs installerFilesExist {
        installer = self.nixosConfigurations.installer.config.system.build.toplevel;
      };
    };
}
