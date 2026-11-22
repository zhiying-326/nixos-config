{
  description = "NixOS configuration for MECHREVO wujie14 (Ryzen 7 8845HS / Radeon 780M)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, home-manager, ... }@inputs:
    let
      system = "x86_64-linux";

      mkHost = extraModules: nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit inputs; };
        modules = [
          home-manager.nixosModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.backupFileExtension = "hm-backup";
            home-manager.extraSpecialArgs = { inherit inputs; };
            home-manager.users.wzy = import ./home/wzy;
          }
          ./hosts/wujie14
        ] ++ extraModules;
      };
    in
    {
      nixosConfigurations = {
        # 真机：btrfs 子卷 + LUKS，systemd-boot
        wujie14 = mkHost [
          ./hosts/wujie14/hardware.nix
          ./hosts/wujie14/disk.nix
        ];

        # 虚拟机：使用 VM 现有的 ext4 根分区与 ESP，其余模块与真机一致
        wujie14-vm = mkHost [ ./hosts/wujie14/vm.nix ];
      };

      # `nix build .#vm` 的快捷方式
      packages.${system}.vm =
        self.nixosConfigurations.wujie14-vm.config.system.build.vm;

      formatter.${system} = nixpkgs.legacyPackages.${system}.nixfmt-rfc-style;
    };
}
