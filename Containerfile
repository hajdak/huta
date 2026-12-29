# Only a Nix to download with: none of this image's store ends up in the huta
# image. It gets the nix and huta-image packages of flake.nix (nixpkgs as pinned by
# flake.lock). By its version, so a new Nix doesn't change the build by itself.
FROM docker.io/nixos/nix:2.36.1 AS bootstrap

ENV NIX_CONFIG="experimental-features = nix-command flakes"
# Into /out/huta, so the image's /huta gets the files the build used. Nix
# fails on a lock out of date with flake.nix (--no-update-lock-file) instead of
# writing a new one into the image.
COPY flake.nix flake.lock /out/huta/

# Nix, statically linked, into /huta/bin: one file, outside /nix. Only from
# the binary cache (--max-jobs 0): Hydra builds nixStatic, but a nixpkgs
# revision it failed for would build it here, with a whole musl toolchain.
RUN nix=$(nix build --max-jobs 0 --no-update-lock-file --no-link \
        --print-out-paths 'path:/out/huta#nix^out') \
    || { echo 'No nixStatic. If the error above says it would have to be built, it is not in the binary cache for this nixpkgs: wait for the next nixos-unstable, or pin flake.lock back.' >&2; exit 1; } \
    && mkdir -p /out/huta/bin \
    && cp -L "$nix/bin/nix" /out/huta/bin/ \
    && cp -P "$nix"/bin/nix-* /out/huta/bin/

# The image package's closure, copied by that Nix into a separate store, so
# what building it needed stays in this stage. /huta/packages/image links to
# it: its store path has the image's hash. Its root, in the project's
# directory in /nix/var/nix/profiles/huta, is made at every start, by
# `huta-start entrypoint`.
#
# /huta/nix is the same store again, as hardlinks, so it takes no space: the
# source the entrypoint copies the image package from into a /nix volume,
# which hides the image's own /nix.
RUN image=$(nix build --no-update-lock-file --no-link \
        --print-out-paths path:/out/huta#huta-image) \
    && /out/huta/bin/nix copy --no-check-sigs --to /out/root "$image" \
    && mkdir -p /out/root/huta \
    && cp -al /out/root/nix /out/root/huta/nix \
    && mkdir /out/huta/packages \
    && ln -s "$image" /out/huta/packages/image

# The huta image, the same for every project, on an empty one: everything in
# it comes from the image package, /huta/packages/image. The project is named
# when the container starts, by its environment (see huta-start):
# HUTA_PROJECT_NAME, HUTA_PROJECT_REPO and HUTA_DOTFILES_REPO.
FROM scratch AS image

# Nix's cache (evaluation results, cache lookups, downloaded flake sources) is
# kept with the store it refers to, in the /nix volume, not in the home one.
ENV NIX_CACHE_HOME=/nix/cache
# A link into the image package, made by `huta-image provision`.
ENV SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt
# Programs built outside Nix: nix-ld, linked as the standard loader, runs them
# with glibc and these libraries from the image package.
ENV NIX_LD=/huta/packages/image/share/nix-ld/lib/ld.so
ENV NIX_LD_LIBRARY_PATH=/huta/packages/image/share/nix-ld/lib
# UTF-8 without a locale package: glibc has C.UTF-8 built in.
ENV LANG=C.UTF-8
# Terminal descriptions, including those of newer terminals (see flake.nix).
ENV TERMINFO_DIRS=/huta/packages/image/share/terminfo
# direnv's configuration: nix-direnv, roots under /nix and ~/work trusted (see
# src/direnv/).
ENV DIRENV_CONFIG=/huta/direnv

# Everything huta adds is in /huta (see docs/architecture.md): in
# /huta/packages, links to the project's profiles, which `huta-start` makes,
# and to the image package, and in /huta/bin, Nix and the huta scripts. Then
# /usr/bin and /bin, with only the links `huta-image provision` makes into the
# image package. Each line goes in front: project first, so its pinned SDKs are
# the ones CI has too, then user, then ~/.local/bin, so nothing installed there
# outside Nix hides a profile's tool.
ENV PATH=/usr/bin:/bin
ENV PATH=/huta/bin:$PATH
ENV PATH=/huta/packages/image/bin:$PATH
ENV PATH=/home/dev/.local/bin:$PATH
ENV PATH=/huta/packages/user/bin:$PATH
ENV PATH=/huta/packages/project/bin:$PATH

# /nix and /huta/nix, in one layer, so their hardlinks stay. Nix runs
# single-user as dev, without a daemon and without root, so dev owns them.
# Nothing may change the owner of store paths later: that would copy them into
# another layer. Numeric, as the dev user doesn't exist before provision.
COPY --from=bootstrap --chown=1000:1000 /out/root /

# Nix, /huta/packages/image, and the flake it's built from.
COPY --from=bootstrap /out/huta /huta

# The base layout, dev and the configuration, as root. No shell before it, so
# in exec form. HUTA_VERSION is the image's version, such as 1.2.3, which
# the release workflow passes; dev for a local build. Declared here, so a new
# version reruns only this and what follows, not the image package's layers.
COPY --chmod=644 src/huta-paths.nu /huta/bin/
COPY --chmod=755 src/huta-image /huta/bin/
ARG HUTA_VERSION=dev
RUN ["/huta/bin/huta-image", "provision"]
# Setup of interactive Nu sessions: the container's environment, from
# /etc/environment, each workspace's, with direnv, and the welcome.
COPY src/huta-shell.nu /usr/share/nushell/vendor/autoload/
# direnv's configuration (DIRENV_CONFIG).
COPY src/direnv/ /huta/direnv/
USER dev
WORKDIR /home/dev

# Last, as they change most often.
COPY --chmod=644 src/huta.nu /huta/bin/
COPY --chmod=755 src/huta src/huta-start /huta/bin/
# Copies what a /nix volume lacks of the image package from /huta/nix, which
# takes a moment if it has it all, and runs `huta-start entrypoint` with it.
# Exec form, without a shell: there's none before the copy. Only for this copy,
# /huta/nix is the only source, and unsigned paths are accepted from it.
ENTRYPOINT ["/huta/bin/nix", "shell", \
    "--option", "substituters", "local?root=/huta", \
    "--option", "require-sigs", "false", \
    "/huta/packages/image", "--command", "/huta/bin/huta-start", "entrypoint", "--"]
CMD ["/huta/bin/huta-start", "command"]
