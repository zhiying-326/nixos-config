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
      hostsDir = ./hosts;

      # 通用主机构造器：共享模块 + home-manager。
      # 加新机器：nixos-generate-config 生成 hosts/<name>/hardware.nix，
      # default.nix 写 stateVersion；有 settings.nix + hardware-report.json 的
      # 目录会自动成为 nixosConfigurations.<name>，无需再改 flake。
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
              # mkDefault：生成的 hosts/<hostname>/settings.nix 会覆盖最终主机名。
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

      # 安装器在 hosts/<hostname>/ 生成 settings.nix + hardware-report.json，
      # 这个目录就自动成为 nixosConfigurations.<hostname>。已提交到仓库的
      # 真机配置也会被 nix flake check / CI 覆盖。
      generatedHostNames = builtins.filter (
        name:
        builtins.pathExists (hostsDir + "/${name}/settings.nix")
        && builtins.pathExists (hostsDir + "/${name}/hardware-report.json")
      ) (builtins.attrNames (builtins.readDir hostsDir));
      generatedHosts = builtins.listToAttrs (
        map (name: {
          name = name;
          value = mkHost {
            hostname = name;
            extraModules = [ (hostsDir + "/${name}") ];
          };
        }) generatedHostNames
      );
      staticHosts = {
        # 真机：MECHREVO 无界14，btrfs 子卷 + LUKS，systemd-boot
        wujie14 = mkHost {
          hostname = "wujie14";
          extraModules = [ ./hosts/wujie14 ];
        };
      };
    in
    {
      # generatedHosts 同名时覆盖 staticHosts（重装后以新生成的配置为准）。
      nixosConfigurations = staticHosts // generatedHosts;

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

      # nix flake check --no-build 覆盖所有已提交/已生成的 host
      checks.${system} = builtins.mapAttrs (
        _: cfg: cfg.config.system.build.toplevel
      ) self.nixosConfigurations;
    };
}
