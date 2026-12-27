{
  description = "The tools of the project in test containers";

  # The same as Yard's: `build` adds its flake.lock.
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { nixpkgs, ... }:
    let
      forAllSystems =
        f:
        nixpkgs.lib.genAttrs [
          "aarch64-linux"
          "x86_64-linux"
        ] (system: f nixpkgs.legacyPackages.${system});

      # Small, as every test container downloads it.
      tools = pkgs: with pkgs; [ lua ];
    in
    {
      packages = forAllSystems (pkgs: {
        yard-project = pkgs.buildEnv {
          name = "yard-project";
          paths = tools pkgs;
        };
      });

      # Without a C compiler, which is a large download.
      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShellNoCC { packages = tools pkgs; };
      });
    };
}
