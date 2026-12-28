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

`test` and `run` use a container without volumes, so they don't touch your
store or home. Both remove their temporary repositories and container
even if setup fails. CI runs `./build test` on every push.

Both containers have a small project and dotfiles of their own, from `test/`,
with `lua` and `hello`. The tests also evaluate the README's example flakes,
which they find by the `<!-- example: … -->` comments. Nothing is
cloned yet, as on a new machine: in `./build run`, start with `yard setup`. It
needs the network, as do the tests.

The `start` check verifies that a fresh yard shows the `yard setup` hint
and starts SSH in development, while CI fails on the empty checkout.
It also checks that `yard update` reports both missing flakes in order.
The `build-cleanup` check uses a stand-in for Podman to fail the repository
copy and verify cleanup for both `run` and `test`.
The `release-tag` check runs the tag validation step from the release
workflow against valid and invalid tags.
The `project-name` check exercises valid names and rejects paths and invalid
characters. The `entrypoint` check verifies that startup writes
`/run/yard/sshd_config` and preserves an existing `~/.ssh/sshd_config`.
The `ssh-keys` check verifies that startup preserves existing files, symlinks
and dangling symlinks in `~/.ssh`.
The `ssh` check compares values received over SSH with the container's
originals, including an empty string, Unicode, spaces, quotes, backslashes,
equals signs, a dollar sign and a hash sign.
The `update` check removes the user flake and verifies that both install
and update report the active profile and leave its tools available.
The `locks` check verifies that `yard update` creates missing locks,
`yard install` rejects missing or outdated ones, and one install reports
both failures when neither profile has a lock.
The `setup` check covers a missing user flake in development and CI. It also
checks that dotfiles checkout preserves untracked and ignored files and
succeeds after the conflicting file is moved aside.
The `profiles` check pairs a working profile with an absent profile, a
missing generation and a missing store path. It and the `interrupted` check
use separate project names to leave the main checkout and profiles intact.
The `interrupted` check simulates a project with an unborn branch and
then a missing `HEAD` file. It checks that `yard setup` preserves local
files and can clone again after the checkout is moved aside.
The `shadowing` check puts other executables named `nu`, `yard` and
`yard-start` first on `PATH`. Startup must still run the image's scripts,
and user commands must still see the modified `PATH`.
The `ci` check runs the entrypoint with `CI=true` after setup. It keeps
the test dotfiles to exercise both profiles. The
[README's CI example](../README.md#set-up-ci) uses a fresh home and skips
the missing user flake. The check runs Lua
from the project profile without an `.envrc`, checks a custom `.envrc`,
then restores `use flake` and checks that the dev shell loads. CI must stop
if the project lacks `flake.nix` or `flake.lock`, the lock is outdated, or
the dev shell fails with or without a cached environment. In development,
the check verifies that startup reports a missing project flake or lock
and still installs the user profile.
The `reload` check runs the interactive Nu hook and verifies that a failed
`.envrc` reload removes the previous workspace's variables and restores `PATH`.
The `workspace` check verifies that
`~/workplace`, a sibling of `~/work`, needs `direnv allow`.

To try a local build in a project, set its `image:` to
`localhost/yard:latest`.

## Update the image's tools

```nu
nix flake update
./build test
```

The build fails with a message if this nixpkgs has no [static
Nix](architecture.md#static-nix) in the binary cache yet: wait for the
next one, or restore `flake.lock`.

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
