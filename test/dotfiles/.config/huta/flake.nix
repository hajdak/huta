{
  description = "The user's tools in test containers";

  # The same as Huta's: `build` adds its flake.lock.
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
    in
    {
      packages = forAllSystems (pkgs: {
        # Small, as every test container downloads it.
        huta-user = pkgs.buildEnv {
          name = "huta-user";
          paths = with pkgs; [ hello ];
        };
      });
    };
}
