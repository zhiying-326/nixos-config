{
  description = "Generic NixOS configuration (Umbriel + Noctalia desktop)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    agenix = {
      url = "github:ryantm/agenix/0.18.0";
      # agenix 默认会拉自己的 home-manager（release-26.05）和 nix-darwin；
      # 跟随根输入 / 置空，避免 flake.lock 里多出未使用的输入。
      inputs = {
        nixpkgs.follows = "nixpkgs";
        home-manager.follows = "home-manager";
        darwin.follows = "";
      };
    };

    disko = {
      url = "github:nix-community/disko/v1.13.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # CachyOS 内核（BORE 调度器 + CachyOS 补丁/调优），release 分支命中二进制缓存。
    # 不要让它 follows 根 nixpkgs：pinned overlay 需要它自带的 nixpkgs 才能命中缓存。
    nix-cachyos-kernel.url = "github:xddxdd/nix-cachyos-kernel/release";

    # Umbriel（Noctalia 官方 Wayland 合成器），随后者自带 NixOS / Home Manager 模块。
    # 用 cachix 分支（CI 已缓存的提交）；不要 follows nixpkgs，Umbriel 必须用
    # 自身锁定的 nixpkgs 构建才能命中 noctalia.cachix.org 二进制缓存。
    umbriel.url = "github:noctalia-dev/umbriel/cachix";

    # 监控面板 Lantel 已暂时停用（独立仓库 https://github.com/zhiying-326/lantel）。
  };

  outputs =
    {
      self,
      nixpkgs,
      home-manager,
      agenix,
      disko,
      nix-cachyos-kernel,
      umbriel,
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
          modules = [
            home-manager.nixosModules.home-manager
            agenix.nixosModules.default
            disko.nixosModules.disko
            umbriel.nixosModules.default
            {
              # pinned overlay 用该 flake 自带的 nixpkgs 构建内核，保证命中二进制缓存。
              nixpkgs.overlays = [ nix-cachyos-kernel.overlays.pinned ];

              # mkDefault：生成的 hosts/<hostname>/settings.nix 会覆盖最终主机名。
              networking.hostName = lib.mkDefault hostname;

              # `nix shell nixpkgs#...` / `nix-shell -p` 与系统锁定的 nixpkgs 一致
              nix = {
                registry.nixpkgs.flake = nixpkgs;
                nixPath = [ "nixpkgs=flake:nixpkgs" ];
              };

              home-manager = {
                useGlobalPkgs = true;
                useUserPackages = true;
                backupFileExtension = "hm-backup";
                sharedModules = [ umbriel.homeModules.default ];
                users.wzy = import ./home/wzy;
              };
            }
            # 生成目录 hosts/<hostname>/ 的 flake attr 就是 hostname；nh os switch
            # 默认按本机 hostname 选 attr，两者一致。NH_FLAKE 指向用户目录下的
            # ~/nixos-config（安装器已把仓库复制到 /home/wzy/nixos-config），
            # 由 mkHost 统一设置，host 目录不再重复。
            (
              { config, ... }:
              {
                home-manager.users.wzy.home.sessionVariables.NH_FLAKE =
                  lib.mkForce "${config.users.users.wzy.home}/nixos-config#${config.networking.hostName}";
              }
            )
            ./modules/ssh-keys.nix
            ./modules/installer.nix
            ./modules/system.nix
            ./modules/boot-theme.nix
            ./modules/packages.nix
            # 通用 secret（age identity + GitHub token）所有主机都要。
            ./modules/secrets.nix
            # profile 模块始终导入，由 installer.profile / installer.mesh /
            # installer.virtualisation 在模块内部用 mkIf 激活。
            ./profiles/desktop.nix
            ./profiles/headless.nix
            ./profiles/mesh.nix
            ./profiles/virtualisation.nix
          ]
          ++ extraModules;
        };

      # 安装器在 hosts/<hostname>/ 生成 settings.nix + hardware-report.json，
      # 这个目录就自动成为 nixosConfigurations.<hostname>。已提交到仓库的
      # 真机配置（如 wujie）也走这条路径，被 nix flake check / CI 覆盖；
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
