{
  description = "Huta: everything the image is made of, and what building it takes";

  # The same in every project, as the image is. The image package's store
  # path has the image's hash (see docs/architecture.md).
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
      packages = forAllSystems (
        pkgs:
        let
          # Use /huta/bin/nix as the fallback too, so nix-direnv doesn't
          # bring a second Nix into the image.
          nixDirenv = pkgs.nix-direnv.override {
            nix = pkgs.writeShellScriptBin "nix" ''exec /huta/bin/nix "$@"'';
          };

          # Libraries for programs built outside Nix, which nix-ld loads them
          # with (NIX_LD_LIBRARY_PATH): libstdc++ for C++ binaries, such as
          # native npm modules and editor servers, and OpenSSL, the library
          # prebuilt binaries miss most often, already in the image for curl,
          # OpenSSH and git. ld.so is glibc's loader
          # (NIX_LD). Laid out as NixOS's programs.nix-ld does.
          nixLdLibraries = pkgs.buildEnv {
            name = "huta-nix-ld-libraries";
            paths = map pkgs.lib.getLib (
              with pkgs;
              [
                stdenv.cc.cc
                zlib
                openssl
              ]
            );
            pathsToLink = [ "/lib" ];
            extraPrefix = "/share/nix-ld";
            ignoreCollisions = true;
            postBuild = ''
              ln -s ${pkgs.stdenv.cc.bintools.dynamicLinker} $out/share/nix-ld/lib/ld.so
            '';
          };
        in
        {
          # Nix, statically linked, so it runs from /huta/bin, outside /nix,
          # which a volume hides: it copies the image package into that /nix
          # at every start. Also the Nix the huta scripts use.
          nix = pkgs.nixStatic;

          # Everything else the image is made of, on top of an empty one: Nu
          # for the huta scripts and the login shell, the tools of the
          # container, and the base layout `huta-image provision` links into /
          # (bash for /bin/sh, env for /usr/bin/env, CA certificates, nix-ld as
          # the standard loader, so binaries built for other distributions
          # run). SDKs, and Podman for a project that runs containers, are in
          # the project profile.
          huta-image = pkgs.buildEnv {
            name = "huta-image";
            paths = with pkgs; [
              nushell
              cacert
              iana-etc # /etc/services and /etc/protocols
              tzdata # /usr/share/zoneinfo, for TZ; without TZ, UTC
              nix-ld
              nixLdLibraries

              bashInteractive
              coreutils
              findutils
              diffutils
              gnugrep
              gnused
              gnutar
              gzip
              xz
              less
              which
              # Terminal descriptions (TERMINFO_DIRS) for programs that draw on
              # the screen, such as less and top: ncurses' own, and Ghostty's
              # (xterm-ghostty), which ncurses may lack. Only its terminfo
              # output, not the application.
              ncurses
              ghostty.terminfo
              gawk # awk, which many scripts and installers assume
              procps # ps, kill, top, free
              curl
              unzip
              gitMinimal # Without Perl, Python, docs and send-email/svn/p4
              openssh

              # Each workspace's environment, with huta's configuration in
              # /huta/direnv (see docs/architecture.md).
              direnv
              # nix-direnv 4.0 redirects Nix's output to a verbose log.
              # Keep progress and errors on stderr in the shell and CI.
              (nixDirenv.overrideAttrs {
                postFixup = ''
                  substituteInPlace "$out/share/nix-direnv/direnvrc" \
                    --replace-fail ' --verbose ' ' ' \
                    --replace-fail ' 2>"$log_path"' ""
                '';
              })
            ];
          };
        }
      );

      # To work on huta itself (.envrc), what `build` needs: Nu, the same as the
      # image's, Podman, the host's in a huta, and Git. The image package doesn't
      # depend on it. Without a C compiler, as nothing here needs one.
      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShellNoCC {
          packages = with pkgs; [
            nushell
            podman
            gitMinimal
          ];
        };
      });
    };
}
