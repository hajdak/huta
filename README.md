<h3 align="center">
  <img src="docs/logo.svg" alt="" width="160">
  <br />
  Yard
</h3>

<p align="center">
  Development containers you and your coding agents can live in.
  <br />
  <a href="#about">About</a>
  ·
  <a href="#getting-started">Getting started</a>
  ·
  <a href="#everyday-use">Everyday use</a>
  ·
  <a href="#advanced-use">Advanced use</a>
  ·
  <a href="#troubleshooting">Troubleshooting</a>
  ·
  <a href="#reference">Reference</a>
  ·
  <a href="docs/architecture.md">Architecture</a>
  ·
  <a href="docs/develop.md">Develop</a>
</p>

## About

Yard gives you and your coding agents a development container for each
project. Keep it running for days, or start a fresh one for a single
agent session or CI job. Connect over SSH or as a Dev Container and work
with the project's SDKs alongside your own tools.

- **One image for every project.** Start from a prebuilt image. Add a tool
  or upgrade an SDK without writing a Dockerfile or rebuilding the image.
- **Describe your tools once.** List them in `flake.nix`. Yard downloads
  them, puts them on `PATH` and sets the environment variables they need.
- **The same versions for everyone.** Commit `flake.lock` so your laptop,
  your teammates and CI use the same project tools.
- **Reproduce an old build.** Check out an earlier commit to get the
  tool versions it pinned, even after the team has moved on.
- **Bring your own setup.** Your editor, shell settings and coding agents
  come from your dotfiles. Update them independently of the project.
- **Work on several branches at once.** Try a new toolchain in one worktree
  while an agent fixes a bug in another using the current one. Each
  worktree loads the tools its branch specifies.
- **Download shared tools once.** Projects that use the same SDK can
  share one copy on disk.
- **Keep your work across upgrades.** Replace the container and pick up
  where you left off. Each project keeps its checkouts, dotfiles and
  shell history in its own home volume.
- **Keep your host clean.** Run development tools and coding agents inside
  the container as an unprivileged user. You choose which host directories
  to share.

Yard is an OCI image for arm64 and x86-64. It works with Podman, Docker
and other container engines. It includes [Nix](https://nixos.org) for
package management and [Nushell](https://www.nushell.sh) for the shell
and scripts. You don't need either on your machine.

## Getting started

Choose a unique `<project>` name and a free `<port>` for each project.
Use lowercase letters, digits, hyphens and underscores, starting with a
letter or digit. Replace the `git@example.com` addresses with your own.

The examples use Podman. With Docker, leave `userns_mode` and `security_opt` out
of `compose.yaml`: they're for Podman.

### Prepare your machine

Once per machine:

1. Install Podman, and Docker Compose, which `podman compose` runs. On macOS
   and Windows, also create and start a Podman machine.
2. Copy your public SSH key to `~/share/ssh`, where yards can read it. Copy it
   rather than link it, as a yard can't follow a link out of `~/share`:

   ```sh
   mkdir -p ~/share/ssh
   cp ~/.ssh/id_ed25519.pub ~/share/ssh/id_ed25519.pub
   chmod go-w ~/share ~/share/ssh ~/share/ssh/id_ed25519.pub
   ```

   OpenSSH checks the key and both directories. Keep them writable only
   by their owner, including when you replace the key. Mount `~/share/ssh`
   read-only in every yard that uses this share.

3. Create the volume for tools. Each yard using this volume can read and
   change the others' profiles and cache. Share it only with trusted projects.

   ```sh
   podman volume create yard-nix
   ```

   For a separate store, choose a different volume name here and in
   `volumes.nix.name` in the project's `compose.yaml`. The example also
   mounts `~/share` separately.

### Add yard to a project

Add these files to the root of the project's repository.

`compose.yaml` describes the container:

<!-- example: compose.yaml -->
```yaml
name: <project>

services:
  yard:
    image: ghcr.io/hajdak/yard:2.0.1
    hostname: ${COMPOSE_PROJECT_NAME}-yard
    # dev as your user, and no SELinux separation, for the ~/share mount.
    userns_mode: keep-id:uid=1000,gid=1000
    security_opt:
      - label=disable
    environment:
      YARD_PROJECT_NAME: ${COMPOSE_PROJECT_NAME}
      YARD_PROJECT_REPO: git@example.com:<project>.git
      # Optional: your dotfiles, with your own tools.
      YARD_DOTFILES_REPO: git@example.com:dotfiles.git
    init: true
    volumes:
      - yard:/home/dev
      - nix:/nix
      - ${HOME}/share:/home/dev/share:rw
      - ${HOME}/share/ssh:/home/dev/share/ssh:ro
    ports:
      - "127.0.0.1:<port>:2222"

volumes:
  yard:
    name: ${COMPOSE_PROJECT_NAME}-yard
  nix:
    name: yard-nix
    external: true
```

`flake.nix` lists the project's SDKs (see [The project
flake](#the-project-flake)), and `.envrc` loads them in each checkout:

<!-- example: .envrc -->
```sh
use flake . --no-update-lock-file
```

This keeps workspace loading from changing `flake.lock`. Run
`yard update project` when you need to create or update it.

**Keep only trusted checkouts in `~/work`.** Yard lets direnv run any
`.envrc` there as `dev` without asking, including changes from a pull or
branch switch. Elsewhere, review the file before running `direnv allow`.

`.devcontainer.json` is for VS Code and other Dev Container clients.
Keep `updateRemoteUserUID` off so `dev` keeps UID 1000, the owner of `/nix`,
even when your Linux user has a different UID.

<!-- example: .devcontainer.json -->
```json
{
  "name": "<project>",
  "dockerComposeFile": "compose.yaml",
  "service": "yard",
  "workspaceFolder": "/home/dev/work/<project>",
  "remoteUser": "dev",
  "updateRemoteUserUID": false,
  "overrideCommand": false,
  "shutdownAction": "none"
}
```

Commit and push them: a yard works on its own clone of the repository.

### The project flake

`flake.nix` in the project names the tools the project needs, for everyone who
works on it and for CI. Edit the `tools` list, and keep the rest:

<!-- example: project -->
```nix
{
  description = "The project's tools";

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

      # One list for both outputs below.
      tools =
        pkgs: with pkgs; [
          # Rust
          cargo
          rustc
          gcc # Linker

          # JVM
          jdk_headless
          maven

          bun
        ];
    in
    {
      # On PATH everywhere in the yard, and in CI.
      packages = forAllSystems (pkgs: {
        yard-project = pkgs.buildEnv {
          name = "yard-project";
          paths = tools pkgs;
        };
      });

      # For each checkout and worktree, through .envrc, with the variables the
      # tools set, such as JAVA_HOME.
      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShell { packages = tools pkgs; };
      });
    };
}
```

Yard uses the names `yard-project` and `default`, so keep them. Find packages at
[search.nixos.org](https://search.nixos.org/packages).

### The user flake

Your dotfiles repository mirrors the layout of your home directory.
For personal tools, add `.config/yard/flake.nix` and push it to the
`main` branch of `YARD_DOTFILES_REPO`. On the first checkout, `yard setup`
uses the project's default branch but always checks out `main` for dotfiles.

The user flake is optional. Removing it later leaves any installed user
profile active. To use the example below, edit the package lists.

<!-- example: user -->
```nix
{
  description = "My tools, in every project's yard";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    # Coding agents, updated daily.
    llm-agents.url = "github:numtide/llm-agents.nix";
  };

  outputs =
    { nixpkgs, llm-agents, ... }:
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
        yard-user = pkgs.buildEnv {
          name = "yard-user";
          paths =
            (with pkgs; [
              bat
              bubblewrap # Needed by Codex
              fd
              gh
              helix
              ripgrep
              starship
            ])
            ++ (with llm-agents.packages.${pkgs.stdenv.hostPlatform.system}; [
              claude-code
              codex
            ]);
        };
      });
    };
}
```

Yard uses the name `yard-user`, so keep it.

The agents have a binary cache of their own. Add it as
`.config/nix/nix.conf`, also in the dotfiles, or they're built from source,
which takes long:

<!-- example: nix.conf -->
```
extra-substituters = https://cache.numtide.com?priority=50
extra-trusted-public-keys = niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g=
```

### Start and connect

1. Add the yard to `~/.ssh/config` on your machine. `ForwardAgent` lets Git in
   the yard use your keys:

   ```
   Host <project>-yard
       HostName localhost
       Port <port>
       User dev
       ForwardAgent yes
   ```

2. In the project, start the container, and connect:

   ```sh
   podman compose up -d
   ssh <project>-yard
   ```

3. In the yard, clone your dotfiles into `~` and the project into
   `~/work/<project>`, and install their tools:

   ```nu
   yard setup
   ```

   If setup fails for one profile, Yard still tries the other. After fixing
   the problem, rerun `yard setup` to install missing profiles. Use
   `yard install` to refresh existing ones.
   See [Troubleshooting](#troubleshooting) for recovery.

4. If a repository has a flake but no `flake.lock` yet, `yard setup` clones
   it and reports that it couldn't install its tools. Create the missing
   lock file and install the tools:

   ```nu
   yard update project
   yard install project
   ```

   For the dotfiles, use `user` in place of `project`. If both locks are
   missing, run `yard update` and `yard install` without a profile name.
   Commit and push the new `flake.lock` in the project or
   `~/.config/yard/flake.lock` in the dotfiles so the next setup needs
   only `yard setup`.

Reconnect to have the new tools in your shell setup, and you're ready to work.

Editors that work over SSH, such as Zed, connect to `<project>-yard` too. VS
Code and other Dev Container clients open the project's `.devcontainer.json`.

## Everyday use

### Start and stop

```sh
podman compose up -d    # start
podman compose stop     # stop
podman compose logs yard
```

A fresh yard prompts you to run `yard setup`. Once the project is cloned,
each start installs the tools the lock files name before accepting
connections. If one profile fails to install, the yard starts with that
profile's previous tools, if any. The other profile can still update.
Check the log for the error and run `yard install` to try again.

### Add a tool

Add it to the project's `flake.nix` if the project needs it, or else to your
own `~/.config/yard/flake.nix`, and install:

```nu
yard install
```

In a Git repository, Nix sees only the files Git tracks, so `git add` a new
`flake.nix` first. If you add a flake or change its inputs, run
`yard update project` or `yard update user` before installing. Commit and
push the change, including `flake.lock`. In another yard, `git pull`,
in the project or in `~`, and run `yard install` there.

### Update tools

```nu
yard update   # the latest versions, in both lock files
yard install  # install them
```

Both commands try the project first, then the user profile, even if the
first fails. To update just your coding agents and other personal tools,
run `yard update user`, then `yard install user`. Use `project` for the
project's tools alone. Commit and push the changed `flake.lock`.

To undo an update, put the old lock file back, and install again:

```nu
cd ~/work/<project>     # or ~/.config/yard
git restore flake.lock  # or git revert, if you committed it
yard install
```

### Work in several worktrees

A directory with an `.envrc` is a workspace: the project's main
checkout, and each of its worktrees. Entering one loads the tools its own
`flake.lock` pins, and leaving it unloads them. So a branch can try a newer SDK
while the others stay as they are.

```nu
cd ~/work/<project>
git worktree add ../<project>-feature
cd ../<project>-feature
```

The first load and changes to the flake can take a moment. If the dev
shell fails to load, look for the Nix error in the terminal or CI log.
Yard unloads the previous environment and keeps the installed profiles
available. See [Troubleshooting](#troubleshooting).

If `flake.nix` imports a local file such as `tools.nix`, tell direnv to
watch it before loading the flake. Otherwise a change to that file alone
can leave the cached dev shell out of date, including in CI.

<!-- example: watch-files -->
```sh
watch_file tools.nix
use flake . --no-update-lock-file
```

Custom `.envrc` files run with Bash's `errexit`, `nounset` and `pipefail`
options. Handle expected failures explicitly and give optional variables
defaults, such as `${PORT:-8080}`.

- **Coding agents:** start each from a shell in its worktree. It inherits the
  tools, and so do the commands it runs.
- **Zed:** set `"load_direnv": "direct"` in its settings.
- **VS Code:** install a direnv extension.
- **Single commands:** `direnv exec <directory> <command>`.

Everything else, such as a command run directly over SSH, gets the tools of
the main checkout.

### See what's installed

```nu
yard status                # this yard, and what's in the shared store
yard list                  # every tool, with its version
yard list | find git       # one of them
yard list workspaces       # the tools of each workspace
yard history               # what each install changed
```

In the yard's shell, `yard list` gives a table: `yard list | where name =~ git`.
So do the parts of `yard status`, such as `yard status projects`. Nu scripts get
them with `use /yard/bin/yard.nu`.

### Free disk space

Run cleanup by hand when yards sharing the store have finished installing
or updating tools. Clearing the shared cache can interrupt those operations.

```nu
yard clean --dry-run  # preview cleanup
yard clean            # delete it
```

By default, Yard removes other projects' tools after 30 days of inactivity
and profile generations replaced more than 30 days ago. It also removes
environments of deleted workspaces in this project and clears Nix's cache
if it exceeds 1 GB. Your checkouts and dotfiles stay in their home volumes.

The preview leaves everything in place. Nix counts only packages already
unused, so cleanup can free more space than the preview shows.

## Advanced use

### Set up CI

Commit `flake.nix` and `flake.lock`. With `CI=true`, Yard stops if either
file is missing, the lock is outdated or a profile fails to install.
Commands run in the checkout with project tools on `PATH` even without
an `.envrc`. Commit the [project's `.envrc`](#add-yard-to-a-project) for
dev shell variables such as `JAVA_HOME`. If `.envrc` is present but fails
to load, the build command won't run.

The following `compose.ci.yaml` replaces your local mounts with the checkout
and a cached `/nix`. It leaves out your home volume, so Yard skips the
missing user flake. If you supply a user flake, Yard installs it even with
`CI=true`. Keep everything the build needs in the project flake.

<!-- example: compose.ci.yaml -->
```yaml
services:
  yard:
    environment:
      # Set by the CI system: a failed install then fails the run.
      CI: ${CI:-}
    userns_mode: !reset null
    security_opt: !reset []
    volumes: !override
      - .:/home/dev/work/${COMPOSE_PROJECT_NAME}
      - ${YARD_NIX_DIR:?set YARD_NIX_DIR to the directory for /nix}:/nix

volumes: !reset {}
```

And a workflow, here for GitHub Actions, in `.github/workflows/ci.yaml`. It
keeps `/nix` in the cache, so a run downloads only what changed. Replace
`cargo test` with your own commands:

<!-- example: ci.yaml -->
```yaml
name: CI

on:
  push:
    branches: [main]
  pull_request:

permissions:
  contents: read

jobs:
  test:
    runs-on: ubuntu-latest
    env:
      YARD_NIX_DIR: ${{ github.workspace }}-nix
    steps:
      - uses: actions/checkout@v7

      - name: Restore /nix
        id: nix
        uses: actions/cache/restore@v6
        with:
          path: ${{ env.YARD_NIX_DIR }}
          key: yard-nix-${{ runner.arch }}-${{ hashFiles('flake.nix', 'flake.lock', 'compose.yaml') }}
          restore-keys: yard-nix-${{ runner.arch }}-

      # The yard runs as user 1000, the runner as another.
      - name: Hand the files to the yard
        run: |
          mkdir -p "$YARD_NIX_DIR"
          sudo chown -R 1000:1000 . "$YARD_NIX_DIR"

      - name: Test
        run: docker compose -f compose.yaml -f compose.ci.yaml run --rm -T yard cargo test

      # Keep only what the current files need. The yard's start fills Nix's cache
      # again, with what it uses.
      - name: Clean /nix
        if: steps.nix.outputs.cache-hit != 'true'
        run: |
          sudo rm -rf "$YARD_NIX_DIR/cache"
          docker compose -f compose.yaml -f compose.ci.yaml run --rm -T yard yard clean --old-generations
          sudo chown -R "$(id -u):$(id -g)" "$YARD_NIX_DIR"

      - name: Save /nix
        if: steps.nix.outputs.cache-hit != 'true'
        uses: actions/cache/save@v6
        with:
          path: ${{ env.YARD_NIX_DIR }}
          key: ${{ steps.nix.outputs.cache-primary-key }}
```

### Run containers from a yard

A project that needs containers, such as a database for its tests, uses the
host's Podman. Add `podman` and `docker-compose` to the project's `tools`, and
Podman's socket to `compose.yaml`:

```yaml
services:
  yard:
    environment:
      CONTAINER_HOST: unix:///run/podman/podman.sock
    volumes:
      - type: bind
        source: ${PODMAN_SOCKET:-/run/user/501/podman/podman.sock}
        target: /run/podman/podman.sock
        bind:
          create_host_path: false
```

The `source` is the socket's path on Linux, or in the Podman machine on macOS
and Windows, and has your user's number there. To find it:

```sh
podman info --format '{{.Host.RemoteSocket.Path}}'
```

If it differs, set `PODMAN_SOCKET` to it, without `unix://`.

With the socket, a yard can start containers that mount any file Podman can
reach. Leave it out if the yard should stay apart from the host, or use [a
Podman machine that sees less](#limit-what-podman-can-reach).

### Give yards their own SSH key

With `ForwardAgent`, Git in a yard uses your machine's keys while you're
connected. For agents that push when you aren't, or for Dev Containers, create
a key for yards, and add its public half to your Git host:

```sh
ssh-keygen -t ed25519 -f ~/share/ssh/id_ed25519_yard
```

Every yard using the read-only SSH mount can read this private key.
Share it only with trusted projects. At startup, each yard links this
key as `~/.ssh/id_ed25519` and your machine's public key as
`~/.ssh/authorized_keys`. Yard leaves existing files and symlinks at
either path alone, even if a link's target is missing.

### Limit what Podman can reach

On macOS and Windows, the default Podman machine mounts your whole home
directory, so a container could mount any of it. Yard needs only `~/share`:

```sh
podman machine stop
podman machine init --volume "$HOME/share:$HOME/share" yard
podman machine start --update-connection yard
```

A new machine has no volumes: create `yard-nix` again.

### Run programs from outside Nix

Programs downloaded elsewhere, such as native npm modules and editor servers,
run as on other Linux distributions, with glibc, libstdc++, zlib and OpenSSL.
One that needs more says "cannot open shared object file": look for it in Nix
instead.

### Upgrade yard

Change the image's version in `compose.yaml`, and recreate the container:

```sh
podman compose up -d
```

| Tag | |
|---|---|
| `2.0.1` | Exactly this version. Recommended, as CI and everyone else use the same |
| `2` | The latest `2.x` |

A new major version, such as `3.0.0`, needs a change in projects: read [what
changed](CHANGELOG.md) first. Others don't. Projects can use different versions
side by side, as long as they have the same major version.

#### From 1.x to 2

Yard 1 and 2 can't share a `/nix` volume: `yard clean` in Yard 1 can delete the
tools of every Yard 2 project. Your checkouts and dotfiles are in the home
volumes, and stay.

To move all projects at once, run `podman compose down` in each, then recreate
the volume:

```sh
podman volume rm yard-nix
podman volume create yard-nix
```

To move them one at a time, create a second volume, and set `volumes.nix.name`
to it in the `compose.yaml` of each project you move:

```sh
podman volume create yard-nix-2
```

Then, for each project, change the image's version, make the [changes to its
flakes](CHANGELOG.md), and run `podman compose up -d`.

### Clean up more, or sooner

```nu
yard clean --days 7           # what hasn't been used for 7 days
yard clean --old-generations  # every old version of tools, however recent
```

A program still running from an old version can break after
`--old-generations`, also in other yards: restart them.

A `result` link from `nix build` doesn't keep anything from being deleted by
another yard: use a flake's `yard-project` or `yard-user`.

### Start over

To reinstall one project's tools from scratch, remove its
[roots in the store](docs/architecture.md#one-nix-store-for-all-projects)
and restart the container. This leaves the checkout in `~/work` intact.

```nu
rm -r /nix/var/nix/profiles/yard/<project>
```

To reset the shared store, run `podman compose down` in every project
using `yard-nix`. Then recreate that volume. Home volumes stay intact.

```sh
podman volume rm yard-nix
podman volume create yard-nix
```

## Troubleshooting

| Symptom | What to check |
|---|---|
| SSH refuses the connection | Run `podman compose logs yard` on the host. SSH starts after profile installation. Check that the port in `~/.ssh/config` matches `compose.yaml`. |
| SSH reports `Permission denied (publickey)` | Check that the host's public key matches yours. If the logs mention bad modes, run `chmod go-w ~/share ~/share/ssh ~/share/ssh/id_ed25519.pub` on the host. Yard preserves any existing `~/.ssh/authorized_keys` in the yard. |
| Git lists files that the dotfiles checkout would overwrite | Move the listed files aside and rerun `yard setup`. |
| Git can't find `origin/main` during dotfiles setup | Check `YARD_DOTFILES_REPO` and make sure its remote has a `main` branch. Then rerun `yard setup`. |
| `yard setup` reports no valid `HEAD` | Repair the checkout or move `~/work/<project>` aside and rerun `yard setup`. Keep the old directory until you've recovered your work. |
| A lock file is missing or outdated | Run `yard update project`, then `yard install project`. Use `user` for dotfiles. Review and commit the changed lock. |
| `yard status profiles` shows `broken` or `not installed` | `broken` means a generation or store path is missing. `not installed` means the profile is absent. Run `yard install project` or `yard install user` to install it. |
| Workspace tools or variables are missing | Check the checkout's `.envrc` and the error from direnv. Fix the error and run `direnv reload` in that workspace. |
| `use flake` fails with a `printf` error | Avoid `%` in worktree paths. The bundled nix-direnv can interpret it as a format specifier. |

## Reference

### Commands

`yard <command> --help` shows more. In the yard's shell, Tab completes commands
and flags.

| Command | |
|---|---|
| `yard setup` | Clone the dotfiles and the project, and install their tools |
| `yard install [project\|user]` | Install what the lock files name |
| `yard update [project\|user]` | Create or update the lock files |
| `yard status` | This yard, and what's in the shared store |
| `yard status [yard\|profiles\|projects\|workspaces]` | One part of it, as data in Nu |
| `yard list [image\|project\|user]` | Installed packages, with versions |
| `yard list workspaces` | The packages of each of the project's workspaces |
| `yard history [project\|user]` | What each install changed |
| `yard clean [--days N] [--old-generations] [--dry-run]` | Delete what no yard has used for 30 days, or `N` |

### Tools and their order

A tool that's in more than one place comes from the first:

| | Defined in | |
|---|---|---|
| `project` | `flake.nix` in the project | The project's SDKs. First, so they're the ones CI has too |
| `user` | `~/.config/yard/flake.nix` in the dotfiles | Your own tools |
| `~/.local/bin` | | What you install outside Nix |
| image | [`flake.nix`](flake.nix) in this repository | The basics: Nu, which is the login shell, bash, coreutils, git, OpenSSH, curl, direnv |

In a workspace, its environment comes before all of these.

Container startup uses the image's Nu, Yard scripts and SSH server even
if you install your own versions. In a shell, you can always run the
image's Yard commands with `/yard/bin/yard`.

### Environment variables

Set in `compose.yaml`:

| Variable | |
|---|---|
| `YARD_PROJECT_NAME` | The project's name and directory in `~/work`. Required. Must match `^[a-z0-9][a-z0-9_-]*$` |
| `YARD_PROJECT_REPO` | The repository `yard setup` clones. Required |
| `YARD_DOTFILES_REPO` | Optional dotfiles repository with a `main` branch |
| `CI` | Set to `true` to stop startup on installation failure. See [Set up CI](#set-up-ci) |
| `CONTAINER_HOST` | Podman's socket (see [Run containers from a yard](#run-containers-from-a-yard)) |
| `TZ` | The time zone, such as `Europe/Warsaw`. UTC without it |

Custom variables such as `DATABASE_URL` also reach SSH sessions. Keep their
values on one line and avoid tabs. Over SSH, newlines and tabs arrive as
the literal characters `\n` and `\t`. Use a file for multiline values.

### Volumes

| Volume | |
|---|---|
| `<project>-yard`, at `/home/dev` | The project's checkouts, your dotfiles and history. `podman compose down -v` deletes it |
| `yard-nix`, at `/nix` | Writable package store, profiles and cache shared by all projects using this volume |

### Terms

| Term | |
|---|---|
| Yard | A project's development container |
| Project | What a yard is for: a repository, checked out in `~/work/<project>` |
| Image | What yards run, the same for every project |
| Version | An image's number, such as `2.0.1`, or `dev` for a local build |
| Image hash | The hash in the Nix store path of [`yard-image`](docs/architecture.md#image-hash). Script-only changes can leave it unchanged |
| Profile | A set of tools on `PATH`: `project`, the project's, or `user`, your own |
| Generation | A profile as one install left it: the current one, or an old one |
| Workspace | A directory with an `.envrc`, such as a project's main checkout or a worktree |
| Environment | The tools and variables a workspace gets, from its own `flake.lock` |
| Root | A link that keeps a package and what it needs in `/nix`; the rest is deleted when cleaning up |
