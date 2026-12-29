# Architecture

How huta works inside, and why. How to use it is in [README.md](../README.md),
and so is [what its terms mean](../README.md#terms). How to build, test and
release it is in [develop.md](develop.md).

## Everything in /huta

Everything huta adds to the image is in `/huta`, so `ls -l /huta` shows the
state of a huta at a glance:

```
/huta/
├── bin/                # Nix, statically linked, and the huta scripts
├── direnv/             # direnv's configuration, for workspace environments
├── flake.nix           # this repository's, what the image package is built from
├── flake.lock
├── nix/                # the image's /nix again, as hardlinks
└── packages/           # what the tools on PATH come from
    ├── image   → /nix/store/<hash>-huta-image
    ├── project → /nix/var/nix/profiles/huta/<project>/project/project
    └── user    → /nix/var/nix/profiles/huta/<project>/user/user
```

Only what other programs look for at standard paths is outside it: `/etc`
(`passwd`, `group`, `nsswitch.conf`, `os-release`, `nix/nix.conf`,
`environment`, CA certificates, `services`, `protocols`), `/bin/sh`,
`/usr/bin/env`, `/usr/share/zoneinfo`, the loader, all generated, most of them
links into `/huta/packages/image`, and Nu's
`/usr/share/nushell/vendor/autoload/huta-shell.nu`.

`/huta/flake.nix` and `flake.lock` are what the image package was built from,
as `/etc/nixos` is for NixOS. Like the rest of the image they're fixed by the
build: change this repository and rebuild. `nix build path:/huta#huta-image` builds
the same package again.

## Nix, the image package and two profiles

Each comes from a package in a flake. Those huta puts together have `huta-` in
front of their name, which tells them apart from a project's own:

| | Package | Flake | Content |
|---|---|---|---|
| `nix` | `nix` | `flake.nix` (huta) | Nix, statically linked (`nixStatic`): `/huta/bin/nix`, outside `/nix`, so it runs before anything is in a `/nix` volume |
| `image` | `huta-image` | `flake.nix` (huta) | Everything else the image is made of: Nu, CA certificates, time zones, [nix-ld](https://github.com/nix-community/nix-ld), direnv, and the container's tools. Fixed by the image: `/huta/packages/image` |
| `project` | `huta-project` | `flake.nix` (project) | The project's SDKs |
| `user` | `huta-user` | `~/.config/huta/flake.nix`, in the dotfiles | Coding agents and tools used interactively |

The image holds only what every huta needs. Anything a project needs, even a
large tool such as Podman, is in its own flake: the image stays small, each
project pins its own versions, and the store keeps once what projects share.

Each project has its own `project` and `user` profiles in the
[shared store](#one-nix-store-for-all-projects). At startup, `huta-start`
points `/huta/packages/{project,user}` at those profiles. This keeps `PATH`
the same in every huta, even before either profile exists.

`huta setup` starts with the dotfiles. `huta install` and `huta update`
start with the project. All three use `for-profiles` to try both in order
and report any failures together.

`flake-dir` finds each profile's flake for install and update. Only
`huta install project` requires a flake. Otherwise a missing flake skips
that profile and Huta reports whether its installed tools remain on `PATH`.
`install-profile` checks for `flake.lock` and builds with
`--no-update-lock-file`. The [recommended `.envrc`](../README.md#add-huta-to-a-project)
passes the same flag to `use flake`, so loading a workspace leaves lock
changes to `huta update`.

Setup and container startup use the same installer. If the project directory
is empty, development startup prompts for `huta setup` and installs only
the user profile if its flake exists. CI always attempts the project install.

`huta setup` clones the project using Git's default branch selection.
For dotfiles it initializes a repository in the existing home directory,
fetches the remote and checks out `origin/main` explicitly. The remote
must have a `main` branch. With `git checkout --no-overwrite-ignore`, even
ignored files can block checkout. After a conflict, `HEAD` still has no
commit, so the next `huta setup` retries the checkout.

For an existing project, `huta setup` checks that `HEAD` resolves to a
commit. It tells Git to use the project's own `.git` so a damaged checkout
cannot fall back to the dotfiles repository in `~`. If the check fails,
Huta leaves the checkout in place for recovery.

After a successful checkout, installation can still fail. On a retry,
`huta setup` installs any missing profile from the existing checkout.
If the profile link resolves, setup skips it. Use `huta install` to
refresh installed profiles.

When configured, each huta checks out the dotfiles in its own home volume.
Updating the user flake in one huta leaves other hutas' checkouts and
profiles unchanged.
In the README example, the agents use the nixpkgs revision that
llm-agents.nix builds, tests and caches them with. The other personal
tools use the revision of `nixos-unstable` pinned by the user flake.

The agents' binary cache is set in `~/.config/nix/nix.conf`, in the dotfiles
too, rather than in the image: it belongs to the flake that needs it. Nix
reads that file after `/etc/nix/nix.conf`, and as it runs as `dev` without a
daemon, every setting in it applies. A flake's own `nixConfig` would need
`accept-flake-config`, which would let any flake add caches.

## How the image is built

In this repository, `src/` has the scripts and the configuration the image gets,
`flake.nix` its packages, and `Containerfile` puts them together. `build`
builds it, and tests it with `test/test`, which runs inside the container, on
the image's own Nu.

The container is one of a project like any other, in `test/`: a project with a
small SDK and a dev shell, and dotfiles with a small tool. `build` makes a Git
repository of each and copies them in, for `huta setup` to clone, so the checks
do what users do. Their flakes have the same only input as huta's, so they get
its `flake.lock` rather than lock files of their own to update.

`./build test` gives the container an anonymous Podman volume at `/nix`.
A second huta mounts that same volume with a separate home and runs
`huta clean`. The first huta checks that its tools and workspace survived.
Removing the test container also removes the volume.

The image is built from scratch: everything in it comes from the flake,
including Nix. `docker.io/nixos/nix` only provides a Nix to download with,
and none of its store ends up in the image.

1. The `bootstrap` stage, on `docker.io/nixos/nix`, gets the `nix`
   package from the binary cache only, never building it (see [Static
   Nix](#static-nix)), and copies the binary to `/huta/bin`. With it, it
   copies the closure of the `huta-image` package into a separate store:
   what building it needed stays in that stage. It links
   `/huta/packages/image` to the package, whose store path has the image's
   hash (see [Image hash](#image-hash)), and makes `/huta/nix`,
   the same store again, as hardlinks.
2. The image starts from `scratch` and copies in `/nix` and `/huta/nix`, in
   one layer, so they take the space of one, owned by `dev`; then `/huta`,
   with Nix, `flake.nix` and `flake.lock`, and the `huta-image` script with
   `huta-paths.nu`, which it needs.
3. `huta-image provision` runs as root with Nu from `/huta/packages/image`,
   in exec form, as there is no shell before it. It writes `/etc/passwd`,
   `/etc/group` with `dev` and `/etc/nsswitch.conf` first, so what follows can
   name users and groups. It links the base layout into `/huta/packages/image`
   (`/bin/sh`, `/usr/bin/env`, the loader, `/etc/ssl/certs`,
   `/etc/services`, `/etc/protocols`, `/usr/share/zoneinfo`), creates `/tmp`,
   `/root` and `dev`'s directories, and writes `/etc/os-release` and
   `/etc/nix/nix.conf`. It creates `/etc/environment`, owned by `dev`, for
   `huta-start` to fill at every start, creates `/run/huta` for `dev` alone
   (mode `0700`), and lets `dev` add the profile
   links to `/huta/packages`, but not delete root's `image` link (mode
   `1775`). Nothing in the image depends on a project.
4. The image copies in `huta-shell.nu`, `direnv/` and, last, `huta.nu`,
   `huta` and `huta-start`, so changing them rebuilds only those layers, not the
   image package.

Each `huta` script runs at a different time: `huta-image` at the build, `huta-start`
when a container starts, and `huta` when you use it. They share the paths in
`huta-paths.nu`, and run on Nu from `/huta/packages/image`, which is also
`dev`'s login shell.

`huta`'s commands are in a module, `huta.nu`. Interactive Nu sessions load it, in
`huta-shell.nu`: Tab completes the commands and their flags, and `huta list`
and the parts of `huta status` give data to filter. They run in the session's own
process, so an edited `huta.nu` needs a new session. They're loaded after the
user's config, whose aliases and commands would replace those the module uses,
so it calls Nu's own as `%ls`, and programs as `^git`. The script `huta` runs the
same commands for everything else, such as Bash, SSH commands and `nu -c`, and
prints text.

`/etc/os-release` names the OS `huta`, not NixOS nor like any distribution:
tools that see those look for what a huta doesn't have, such as
`nixos-rebuild` or `apt-get`. Its `VERSION_ID` is the image's version, from
the `HUTA_VERSION` build argument the release workflow passes, which tools
compare as a version number. The argument is declared just before
`provision`, so a new version reruns only that and what follows, not the
image package's layers. A local build has `dev`. The `BUILD_ID` field
holds the [image hash](#image-hash).

### Static Nix

Nix in `/huta/bin` is nixpkgs' `nixStatic`, from the same nixpkgs as the rest,
so it runs from outside `/nix`, which a volume hides. Hydra builds and caches
it, but it's not among the jobs a channel waits for: a nixpkgs revision it
failed for has none in the cache. The build gets it from the cache only
(`--max-jobs 0`), so it fails then, with a message, instead of building it and
a musl toolchain, which takes long.

## Container start

The entrypoint, `nix shell /huta/packages/image --command /huta/bin/huta-start
entrypoint`, first copies what `/nix` lacks of the image package (see [Image
hash](#image-hash)). Then `huta-start entrypoint` sets the container
up for its project, from its environment, which has to name one:

1. checks that `HUTA_PROJECT_NAME` matches `^[a-z0-9][a-z0-9_-]*$` before
   using it as a directory name in `~/work` and `/nix`, then creates
   `~/work/<project>`, and `~/.config/nushell`, as without it Nu's first session
   writes a default `config.nu` and `env.nu` there, which could conflict with
   the dotfiles;
2. links `project` and `user` in `/huta/packages` to the project's profiles;
3. adds a root for the image package to the project's directory in `/nix`, and
   marks the project as used, for `huta clean`;
4. installs the profiles independently. A failed install leaves that profile's
   previous generation in place, if any. Startup reports the failure and
   continues except in CI;
5. links the SSH keys from `~/share/ssh`, preserving existing files and symlinks,
   and creates sshd's host key in the home volume, once, so the huta keeps its
   identity across image rebuilds;
6. writes `/etc/environment` and `/run/huta/sshd_config` outside the home volume;
7. runs the container's command in the project's directory. By default it's
   `/huta/bin/huta-start command`: sshd in the foreground, as `dev` on port 2222, and in
   the background it marks the project as used every minute. Huta's own
   commands run directly. For other commands, the entrypoint runs
   `direnv exec .` if the checkout has an `.envrc`, and runs the command
   directly otherwise.

`huta-start entrypoint` and `./build run` accept strings, booleans and
`nothing` because Nu parses `true`, `false` and `null` as values. Both
convert them back to strings before running the command. The image's
`ENTRYPOINT` ends with `--` so Nu leaves the command's flags alone.

Profile installation finishes before sshd accepts connections. Huta writes
the server configuration to `/run/huta/sshd_config` on each start and leaves
`~/.ssh/sshd_config` untouched. The host key persists in `~/.ssh/host_keys`.

OpenSSH's default `StrictModes` checks ownership and permissions along the
resolved path of `~/.ssh/authorized_keys`. With Huta's symlink, this includes
`~/share`, `~/share/ssh` and the public key. The host sets their permissions.
The Compose example mounts `~/share/ssh` read-only inside the writable
share. Replacing the key on the host takes effect at the next login.

### The environment of sessions

The container's environment (`PATH`, the `HUTA_*` variables, `NIX_LD`, `LANG`,
`TZ`, `TERMINFO_DIRS`, `DIRENV_CONFIG`, and what a project's `compose.yaml` adds)
is what `podman exec` and Dev Containers get. Not everything inherits it, so
`huta-start entrypoint` writes it to `/etc/environment` too, without what
belongs to a process or a session, such as `HOME` and `TERM`:

- sshd passes it to SSH sessions with `SetEnv`;
- tools such as Rex read `/etc/environment` for SSH remotes, and see only
  that and `PATH`;
- Nu sessions read it with `huta-shell.nu`, in Nu's vendor autoload directory,
  which Nu loads after the user's config. It only adds the variables that
  aren't set and the `PATH` entries that are missing, so a session with a
  cleared environment gets them too, and one that set its own keeps them.

`huta-start` quotes each `NAME=value` in `SetEnv` as a JSON string.
sshd reads escaped quotes and backslashes, but leaves `\n` and `\t` as
literal text. SSH sessions therefore lose the distinction between a newline
or tab and its written escape sequence.

### PATH

The [profile and image tools](../README.md#tools-and-their-order) come
first on `PATH`, followed by `/huta/bin` for Nix and the Huta scripts,
then `/usr/bin` and `/bin`. A workspace can prepend its own tools.

Startup calls `/huta/bin/huta-start`, `/huta/bin/huta` and
`/huta/packages/image/bin/sshd` by absolute path. Both scripts name
`/huta/packages/image/bin/nu` in their shebang. This keeps those programs
independent of the installed profiles while leaving `PATH` available to
other tools, including Git, Nix and direnv.

## One Nix store for all projects

The [development example](../README.md#add-huta-to-a-project) mounts
`huta-nix` at `/nix` in every huta. Projects that use the same store path
download and store it once. Each project has its own directory of roots,
but every container using the volume runs Nix as `dev` (UID 1000), the
owner of `/nix`. A process in one huta can change another project's
profile links. Use separate volumes for projects that need independent
stores. The Dev Container example disables UID remapping to keep `dev`
at UID 1000 on Linux. The example also shares `~/share` separately.

Nix locks the store during concurrent installs. The shared cache
(`NIX_CACHE_HOME=/nix/cache`) holds evaluation results and downloaded
flake sources. When it exceeds 1 GB, `huta clean` deletes it without
checking for other users. An install or update in progress may fail.
Retry it after cleanup so Nix can fetch what it needs.

Garbage collection affects every project using a store. A root in one
huta's home volume is invisible to other hutas. Huta keeps its roots in
`/nix` so every huta sharing that store sees them during collection.

```
/nix/var/nix/profiles/huta/
└── <project>/                      # its time: when a huta last used it
    ├── image/
    │   └── <version>               → /nix/store/<hash>-huta-image
    ├── project/
    │   ├── project                 → project-<n>-link
    │   └── project-<n>-link        → /nix/store/<hash>-huta-project
    ├── user/
    │   ├── user                    → user-<n>-link
    │   └── user-<n>-link           → /nix/store/<hash>-huta-user
    └── workspaces/
        └── <path>/                 # with + for /
```

`huta clean` checks the modification time of each other project's directory.
Startup sets it once. The default SSH command refreshes it every minute.
Custom commands only get the startup timestamp. Each profile has a separate
directory so that deleting an old generation leaves the project time intact.

`huta clean --dry-run` lists the projects and workspace environments
Huta would remove, then runs `nix-collect-garbage` in dry-run mode.
The roots still exist during the preview. For example, a package kept
only by an inactive project still counts as in use until cleanup removes
that project's directory.

Each `-<n>-link` is a profile generation and a root of its own. Nix finds
roots at any depth in its profiles directory, and `nix-collect-garbage`
can find old generations there. Nix also maintains links to some roots
under `/nix/var/nix/gcroots/auto`.

`huta status profiles` follows each profile link through its current
generation to the store. A missing profile link means `not installed`.
A broken link at either step gives `broken` in the store path column and
leaves the generation and installation time empty. The other profile
still reports its own state.

### Image hash

Nix-built programs run only from `/nix/store`, and the `/nix` volume hides the
image's own `/nix`. So the image package, with Nu and what the base layout
links to, must be in the shared `/nix` too. The entrypoint puts it there: Nix
from `/huta/bin`, which needs nothing from `/nix`, runs `nix shell
/huta/packages/image` with `/huta/nix` as its only substituter, which copies
in what `/nix` lacks of the package, and then runs `huta-start entrypoint`.
`/huta/nix` is the image's `/nix` again, under a path no volume hides, as
hardlinks, so it takes no space. Without a volume, or with one that has the
package, nothing is copied; that takes a moment. This works with any `/nix`: a
named volume, a bind mount such as CI's, or none.

`huta status container` shows the release version and the first 32 characters of
the store path's basename, the `<hash>` in `/nix/store/<hash>-huta-image`.
This hash identifies the Nix package for one architecture. The build copies
Huta's scripts into the container separately. A script-only change can
therefore produce a different OCI image digest with the same image hash.

Each project's `image/<version>` root points to the package its huta last
started with. `huta status projects` reads the version from the link name
and the hash from its target. When no roots keep the package, cleanup can
collect it. A later start can copy it back. Hutas running different images
can share `/nix` as long as their Nix versions agree on the store database
format.

## Workspace environments

Each workspace's environment is its project flake's dev shell, loaded with
[direnv](https://direnv.net) and
[nix-direnv](https://github.com/nix-community/nix-direnv), from the
project's `.envrc` with `use flake . --no-update-lock-file`. The image and
user profile are the same in every workspace. nix-direnv watches
`flake.nix` and `flake.lock` to decide when to refresh its cache.
List other local files the shell depends on with `watch_file` before
`use flake` (see [Work in several worktrees](../README.md#work-in-several-worktrees)).

In development and CI, `direnvrc` calls `nix_direnv_disallow_fallback` so
a failed evaluation cannot reuse a previous dev shell. It also enables
`strict_env` so a failed `use flake` stops the rest of `.envrc` and
`direnv exec` exits before running the command.

In Nu, `huta-shell.nu` adds a `pre_prompt` hook that runs `direnv export
json`, as direnv's documentation does, rather than a hook on directory
changes, so it also notices edits to `.envrc` or `flake.lock`. Even when
direnv exits with an error, the hook applies the JSON changes that unload
the previous environment. It removes variables marked as null and keeps
`PATH` as a list. direnv's messages go straight to the terminal, so a long
first load shows its progress.

`DIRENV_CONFIG` points to `/huta/direnv`, copied from `src/direnv/`.
The trusted prefix `/home/dev/work/` covers every checkout below it.
direnv can run a new or changed `.envrc` as `dev` at the next prompt or
during `direnv exec`, without approval. The trailing slash excludes
siblings such as `~/workplace`. Outside the prefix, review the file and
run `direnv allow` when prompted.

Each workspace's cache and GC roots live under `workspaces/<path>` in
the project's [roots directory](#one-nix-store-for-all-projects).
Separate homes can have identical workspace paths. The name encodes
`/` as `+`, as in `+home+dev+work+gym` for `~/work/gym`, and literal `+`
and `%` as `%2B` and `%25`. This lets `huta clean` recover the path and
check whether the workspace still exists. Each load sets the directory's
modification time, which `huta status` shows.

Using the path as the directory name makes workspaces easy to find in
`/nix`. The entire encoded path must fit in one filename on the filesystem
backing `/nix`, typically 255 bytes. Each literal `+` or `%` takes three
bytes after encoding. Huta can decode both, but the bundled nix-direnv
passes watched paths to `printf` as format strings. A path containing
`%2B`, for example, can fail to load with `use flake`.

`huta list workspaces` reads the project's directories there. A directory's
packages are the `nativeBuildInputs` of nix-direnv's cached environment: the
dev shell's `packages`, without what the standard environment adds to `PATH`.

nix-direnv uses the Nix on `PATH`, `/huta/bin/nix`. The image points its
fallback at the same binary to avoid bundling a second Nix. nix-direnv
4.0 sends verbose output from `nix print-dev-env` to `nix-output.log`.
Huta's flake restores normal verbosity and keeps that command's progress
and errors on stderr so they reach the terminal and CI logs.

## nix-ld

A binary built for other distributions asks for the standard loader,
`/lib/ld-linux-aarch64.so.1` or `/lib64/ld-linux-x86-64.so.2`. There, the
image links nix-ld, which runs it with glibc's loader and the libraries in
`/huta/packages/image/share/nix-ld/lib` (`NIX_LD`, `NIX_LD_LIBRARY_PATH`),
laid out as NixOS's `programs.nix-ld` does: libstdc++, zlib and OpenSSL. Those
are already in the image for its own tools, so they cost only links.

## Terminals and time zones

`TERMINFO_DIRS` points at the image's terminal descriptions: ncurses' own, and
Ghostty's (`xterm-ghostty`), which ncurses may lack, from Ghostty's
`terminfo` output only, not the application. Programs that draw on the
screen, such as `less` and `top`, need the description of the terminal you
connect from.

`tzdata` is linked as `/usr/share/zoneinfo`, where glibc, Go, Rust and Python
look for time zones, so `TZ` needs nothing else. `LANG` is `C.UTF-8`, which
glibc has built in.

## CI

With `CI=true`, a failed install stops the container before its command
runs, even if the cached `/nix` holds an older profile. The project profile
is required even without an `.envrc`. When present, `.envrc` determines
whether to load the dev shell (see [Workspace environments](#workspace-environments)).

Startup runs `huta install` for both profiles. The
[CI example](../README.md#set-up-ci) mounts the checkout and a cached
`/nix` but leaves out the development home volume. Without
`~/.config/huta/flake.nix`, Huta reports the missing user flake and skips
its installation. If that flake exists, its lock and installation must
succeed too. Skipping installation leaves any previously installed user
profile in the cached store available on `PATH`.
