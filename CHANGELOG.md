# Changelog

What changes for those who use yard. How it's released is in
[docs/develop.md](docs/develop.md#release).

## Unreleased

- Nu no longer writes a default `config.nu` and `env.nu` to `~/.config/nushell`
  in a new yard, where they could conflict with the dotfiles. Existing files
  stay: delete them if you don't use them.

## 2.0.1 (2026-12-28)

- Updated the image's packages, including nix-direnv 4.0.0, curl 8.24.0,
  GNU Awk 5.4.2 and OpenSSL 3.5.10. Nix 2.35.6+1 includes a fix for curl 8.24.
- If a custom `.envrc` still calls `nix_direnv_watch_file`, switch to
  `watch_file`. nix-direnv 4.0 removed the deprecated name.

## 2.0.0 (2026-12-28)

### Change in your projects

- Mount `~/share/ssh` read-only as in the [Compose example](README.md#add-yard-to-a-project).
  OpenSSH checks the permissions of the public key and its directories.
  On the host, run `chmod go-w ~/share ~/share/ssh ~/share/ssh/id_ed25519.pub`.
- Set `"updateRemoteUserUID": false` in `.devcontainer.json` so Linux
  Dev Container clients keep the UID that owns the Nix store.
- Use `use flake . --no-update-lock-file` in `.envrc` to keep workspace
  loading from updating the lock. Add `watch_file` before it for local
  files imported by the flake.
- `YARD_PROJECT_NAME` must start with a lowercase letter or digit and contain
  only lowercase letters, digits, hyphens and underscores.
- Workspace environments now load strictly in development and CI. A failed
  dev shell no longer falls back to the previous one. Custom `.envrc` files
  run with Bash's `errexit`, `nounset` and `pipefail` options.
- Yard 2 requires a fresh `yard-nix` volume. Do not share it with Yard 1
  containers. Your checkouts and dotfiles stay in their home volumes. See
  [how to move](README.md#from-1x-to-2).
- `/yard/image` is now `/yard/packages/image`, and `/yard/profiles/project` and
  `/yard/profiles/user` are `/yard/packages/project` and `/yard/packages/user`.
  Change them where your dotfiles or editor settings name them.
- Commit a `flake.lock` alongside each `flake.nix` in the project and dotfiles.
  `yard install` and `yard setup` require an up-to-date lock for each profile.
  Run `yard update project` or `yard update user` to create or update it.
- In `flake.nix`, rename the package `project` to `yard-project`, and in your
  dotfiles' `.config/yard/flake.nix`, `user` to `yard-user`.
- `yard clean --all` is now `yard clean --old-generations`, in CI too.
- `yard list worktrees` is now `yard list workspaces`.

### New

- In the yard's shell, Tab completes yard's commands and flags, and they give
  tables to filter.
- `yard clean --dry-run` previews cleanup. The space estimate excludes
  packages that become unused only after cleanup removes their roots.
- The container's command, such as CI's, runs in the project's directory
  with its workspace environment if an `.envrc` is present.
- SSH sessions receive custom variables from `compose.yaml`. Newlines and
  tabs arrive as literal `\n` and `\t`.
- Workspaces can be outside `~/work`, after `direnv allow`.
- The welcome names the project.

### Fixed

- Rerunning `yard setup` after a successful checkout retries missing
  profiles and skips installed ones.
- `yard status profiles` now shows `broken` for a missing generation or
  store path and still reports the other profile.
- `./build run` and `./build test` clean up temporary repositories and the
  container when setup fails.
- `yard setup` reports a project checkout with a missing or invalid `HEAD`
  and leaves its files untouched. Move it aside and rerun setup to clone again.
- Startup preserves existing SSH key symlinks, even if the target is missing.
- If one profile fails to install, the startup warning no longer implies
  that both profiles stayed unchanged.
- Startup writes the SSH server configuration to `/run/yard/sshd_config`,
  leaving `~/.ssh/sshd_config` untouched.
- If you remove the user flake, `yard install user` and `yard update user`
  now tell you when the installed profile remains active.
- Installing another `nu`, `yard`, `yard-start` or `sshd` no longer replaces
  the one Yard uses during container startup.
- A fresh yard now prompts you to run `yard setup` without reporting an
  installation failure.
- Container commands and `./build run` now accept `true`, `false` and `null`
  as command names or arguments. With `./build run`, put `--` before a
  command with flags, as in `./build run -- git --version`.
- `yard setup` preserves existing files that conflict with your dotfiles,
  including files Git ignores. Move them aside and rerun `yard setup`.
- After a failed workspace reload, Nu removes the previous environment's
  variables and restores `PATH`.
- `yard install` now reports a missing optional user flake in CI too.
- With `CI=true`, Yard stops if the project's `flake.nix` or `flake.lock` is
  missing, the lock file needs an update, or the dev shell fails to load.
- Directories such as `~/workplace` now need `direnv allow`. Only directories
  under `~/work` are trusted automatically.
- `yard clean` keeps the tools of a yard that has run for long without a restart.
- `yard setup` and `yard update` go on with the project if the dotfiles fail, and
  the other way round.

## 1.0.0 (2026-12-20)

The first release.
