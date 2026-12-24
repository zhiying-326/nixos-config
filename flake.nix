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
      # agenix 默认会拉自己的 home-manager（release-26.05）和 nix-darwin；
      # 跟随根输入 / 置空，避免 flake.lock 里多出未使用的输入。
      inputs.home-manager.follows = "home-manager";
      inputs.darwin.follows = "";
    };

    disko = {
      url = "github:nix-community/disko/v1.13.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # 监控面板：独立项目 https://github.com/zhiying-326/lantel。
    # 只在本仓库做 host/设备清单等站点配置，代码与 NixOS 模块由 lantel 提供。
    lantel = {
      url = "github:zhiying-326/lantel";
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
      lantel,
      ...
    }:
    let
      system = "x86_64-linux";
      inherit (nixpkgs) lib;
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
          specialArgs = { inherit lantel; };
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
            ./modules/installer.nix
            ./modules/system.nix
            ./modules/packages.nix
            # 通用 secret（age identity + GitHub token）所有主机都要；
            # mesh 专用 secret 由 profiles/mesh.nix 另行导入。
            ./modules/secrets.nix
          ]
          ++ extraModules;
        };

      # 安装器在 hosts/<hostname>/ 生成 settings.nix + hardware-report.json，
      # 这个目录就自动成为 nixosConfigurations.<hostname>。已提交到仓库的
      # 真机配置（samsung、t14 等）也走这条路径，被 nix flake check / CI 覆盖；
      # 不再另设 staticHosts——它只会被同名 generated host 覆盖，且
      # hardware.nix 依赖 hardware-report.json，重复声明救不了缺文件的场景。
      generatedHostNames = builtins.filter (
        name:
        builtins.pathExists (hostsDir + "/${name}/settings.nix")
        && builtins.pathExists (hostsDir + "/${name}/hardware-report.json")
      ) (builtins.attrNames (builtins.readDir hostsDir));
      generatedHosts = builtins.listToAttrs (
        map (name: {
          inherit name;
          value = mkHost {
            hostname = name;
            extraModules = [ (hostsDir + "/${name}") ];
          };
        }) generatedHostNames
      );
    in
    {
      nixosConfigurations = generatedHosts;

      # Loom（安装器前端）源码在 installer/loom/；静态二进制随仓库携带
      # （installer/bin/loom），用 ./installer/update-loom.sh 重建。
      packages.${system} =
        let
          pkgs = nixpkgs.legacyPackages.${system};
          loomVersion = (fromTOML (builtins.readFile ./installer/loom/Cargo.toml)).package.version;
        in
        {
          default = self.packages.${system}.loom-static;
          loom = pkgs.rustPlatform.buildRustPackage {
            pname = "loom";
            version = loomVersion;
            src = ./installer/loom;
            cargoLock.lockFile = ./installer/loom/Cargo.lock;
          };
          loom-static = pkgs.pkgsStatic.rustPlatform.buildRustPackage {
            pname = "loom-static";
            version = loomVersion;
            src = ./installer/loom;
            cargoLock.lockFile = ./installer/loom/Cargo.lock;
          };
        };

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
            ];
          };

          # Loom Rust 开发环境：cd installer/loom && nix develop ../..#loom
          loom = pkgs.mkShell {
            packages = with pkgs; [
              rustc
              cargo
              clippy
              rustfmt
              rust-analyzer
              nixfmt
            ];
            RUST_SRC_PATH = "${pkgs.rustPlatform.rustLibSrc}";
          };
        };

      # nix flake check --no-build 覆盖所有已提交/已生成的 host
      checks.${system} = builtins.mapAttrs (
        _: cfg: cfg.config.system.build.toplevel
      ) self.nixosConfigurations;
    };
}
