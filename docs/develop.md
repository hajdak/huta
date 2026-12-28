# Develop

How yard works inside, and why, is in [architecture.md](architecture.md).

## Build and test the image

`build` needs Nu, Podman and Git. In a yard with [access to the host's
Podman](../README.md#run-containers-from-a-yard), a checkout in `~/work`
has them, from its dev shell.

```nu
./build image  # build it, as localhost/yard:latest
./build test   # build it as yard:test, and test it
./build run    # build it as yard:test, and open a shell in it
./build run -- git --version  # run a command with flags
```

Put `--` before the command to pass its flags through to the container.
Without flags, `./build run bash` works too.

Both `test` and `run` use a disposable home and Nix store. They remove their
containers and temporary repositories even if setup fails. The tests also
use an anonymous Podman volume for `/nix` so two yards can share it. CI
runs `./build test` on every push, and for pull requests from forks.

The project and dotfiles in `test/` provide Lua and Hello. In `./build run`,
start with `yard setup` to clone them and install their tools. Setup and
the tests need network access.

To try a local build in a project, set its `image:` to
`localhost/yard:latest`.

### Checks in `./build test`

**Build and examples**

- `syntax` parses the Nu scripts and Bash configuration.
- `release-tag` runs the release workflow's tag check on valid and invalid tags.
- `build-cleanup` makes a stand-in for Podman fail during repository copying
  and checks that both `run` and `test` clean up.
- `build-run` checks the default shell, arguments passed to Podman,
  including flags and empty strings, and the exit code returned to the caller.
- `readme` evaluates the example flakes marked with `<!-- example: … -->`.
  A local flake replaces `llm-agents`, so it doesn't check that the real one
  has the packages.
- `readme-ci` checks the README's Dev Container UID setting, `.envrc`,
  Compose mounts, CI overrides, cache paths and workflow commands.
- `website` checks that the website has the text of the README's About
  section, and that the files and the parts of the logo it uses exist.

**Startup and SSH**

- `start` checks the setup hint, missing flakes in development and CI, and
  SSH startup with a failing `sshd` first on `PATH`.
- `project-name` accepts valid names and rejects paths and invalid characters.
- `mark` checks the image root, project timestamp and background refresh.
- `shadowing` puts other programs named `nu`, `yard` and `yard-start` first
  on `PATH`. Startup must use the image's scripts and preserve the user's
  command search order.
- `entrypoint` checks the working directory, environment, arguments, exit
  codes and separation of `/run/yard/sshd_config` from the user's files.
- `ci` runs with no `.envrc`, a custom one and the recommended one. It
  checks that failed installs or dev shells stop CI, even with a cached
  environment, and that loading the workspace preserves a stale lock.
  It also checks that the prompt's `direnv export json` and the container
  command both report the original Nix error.
- `ssh-keys` checks that startup preserves files and symlinks, including
  dangling symlinks, in `~/.ssh`.
- `ssh` verifies that OpenSSH refuses a group-writable key and accepts it
  after the README's permission fix. It runs both profiles' tools over SSH
  and checks empty values, Unicode and shell metacharacters.

**Checkouts and profiles**

- `setup` covers missing dotfiles in development and CI, conflicting files
  and retrying failed installations while skipping installed profiles.
- `interrupted` checks that an incomplete checkout keeps local files and
  setup can clone again after the directory is moved aside.
- `profiles` pairs a working profile with an absent or broken one.
- `install` and `update` check that a project failure still lets the user
  profile proceed. Removing the user flake leaves installed tools available.
- `history` adds a project tool and reverts the change, checking generation
  numbers, store paths and the history of both profiles.
- `locks` checks that updates create missing locks, installs reject missing
  or outdated locks and both failures are reported together.
- `list` checks package names, outputs and interactive tables.

**Shell and workspaces**

- `completions` and `welcome` check the interactive shell's commands, flags
  and greeting, and that starting it writes no default configuration.
- `overrides` checks Yard with user aliases, replacement commands and
  trash enabled.
- `workspace` checks that the README's `watch_file` example refreshes the
  shell when only an imported file changes. It also loads worktrees with
  special characters and a 255-byte path.
  It checks that `a+b` and `a%2Bb` have distinct caches and that
  `~/workplace`, a sibling of `~/work`, needs `direnv allow`.
- `reload` checks that a failed `.envrc` reload unloads the old environment
  and restores `PATH`, and that direnv's messages appear during a load.

**Cleanup**

- `clean-dry-run` previews cleanup and checks that nothing was deleted.
- `clean` checks which projects, workspaces, tools and caches survive.
- `shared-store` checks that cleanup in a second yard removes an inactive
  project and keeps the first yard's profiles and workspace.

## Update the image's tools

```nu
nix flake update
./build test
```

The build fails with a message if this nixpkgs has no [static
Nix](architecture.md#static-nix) in the binary cache yet: wait for the
next one, or restore `flake.lock`.

## Website

<https://hajdak.github.io/yard/> is `docs/index.html`, with `docs/logo.svg`.
GitHub Pages publishes `docs/` from `main` at every push, as it is:
`docs/.nojekyll` turns off Jekyll. The repository's settings, under Pages,
select the branch and the directory.

The page repeats the README's About section: change both. Its script moves the
robot by the `robot-*` classes in `logo.svg`: keep them when you redraw it. The
font, Sora, is in `docs/fonts/` with its license.

## Release

Use a tag of the form `vMAJOR.MINOR.PATCH`, optionally followed by a
pre-release suffix such as `-rc.1`. Omit build metadata such as `+build.5`.
The release workflow checks the tag and release notes before starting CI.

In [CHANGELOG.md](../CHANGELOG.md), rename `Unreleased` to the version and its
date, such as `2.0.0 (2026-12-31)`, commit, and push a version tag:

```nu
git tag v2.0.0
git push origin v2.0.0
```

- **Major** (`3.0.0`): projects have to change something.
- **Minor** (`2.1.0`): something new.
- **Patch** (`2.0.1`): a fix, or newer packages.

GitHub Actions tests the image, builds it for both architectures and pushes it to
`ghcr.io/hajdak/yard` as `2.0.0`, `2.0`, `2` and `latest`. A pre-release, such
as `v2.1.0-rc.1`, is tagged only as itself.

Then it makes a GitHub release with the version's section of the changelog, or
`Unreleased` for a pre-release. Without one, nothing is released.
