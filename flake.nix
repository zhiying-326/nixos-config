{
  description = "Loom — weave your system: a ratatui installer frontend with pluggable distro backends";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
    in
    {
      packages = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          default = self.packages.${system}.loom;
          loom = pkgs.rustPlatform.buildRustPackage {
            pname = "loom";
            version = "0.4.0";
            src = ./.;
            cargoLock.lockFile = ./Cargo.lock;
          };

          # 全静态 musl 二进制：不依赖目标机的 nix store / glibc，
          # 拷到任意 x86_64 Linux（含任意 live ISO）即可运行。
          loom-static = pkgs.pkgsStatic.rustPlatform.buildRustPackage {
            pname = "loom-static";
            version = "0.4.0";
            src = ./.;
            cargoLock.lockFile = ./Cargo.lock;
          };
        }
      );

      devShells = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          default = pkgs.mkShell {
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
        }
      );

      formatter = forAllSystems (system: nixpkgs.legacyPackages.${system}.nixfmt-tree);
    };
}
