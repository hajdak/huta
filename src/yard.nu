# The yard commands: a module, which interactive Nu sessions load (see
# yard-shell.nu), so they complete them and get tables from them, and which the
# script yard runs for everything else.

use std-rfc/str
use ./yard-paths.nu *

# Nix's cache (NIX_CACHE_HOME), and the size from which `yard clean` deletes it.
const cache_dir = '/nix/cache'
const max_cache_size = 1GB

# Clone the dotfiles and the project, and install their profiles.
#
# Dotfiles repo in home dir and project repo in work dir, each followed by its
# profile, from the flake of what was cloned: user from the dotfiles, project
# from the project. If one fails, the other is still set up.
export def setup [] {
  for-profiles 'set up' [user project] {|name|
    match $name {
      user => { setup-dotfiles }
      project => { setup-project }
    }
  }
}

def setup-dotfiles [] {
  # A failed fetch or checkout leaves .git without a commit. Retry it next time.
  let is_cloned = (
    do { ^git -C $home_dir rev-parse --verify --quiet HEAD } | complete | get exit_code
  ) == 0
  if $is_cloned {
    print $'The dotfiles are already in ($home_dir). To install their tools again, run `yard install user`.'
    return
  }
  if ($env.YARD_DOTFILES_REPO? | is-empty) {
    print 'No YARD_DOTFILES_REPO, so no dotfiles to clone.'
    return
  }
  print $'Cloning dotfiles from ($env.YARD_DOTFILES_REPO) into ($home_dir)'
  %cd $home_dir
  ^git init --initial-branch main
  let set_remote = if 'origin' in (^git remote | lines) { 'set-url' } else { 'add' }
  ^git remote $set_remote origin $env.YARD_DOTFILES_REPO
  ^git fetch
  # The home volume can already contain files, even ones Git ignores.
  ^git checkout --track --no-overwrite-ignore origin/main
  ^git config status.showUntrackedFiles no
  install user
}

def setup-project [] {
  let dir = project-dir
  if ($dir | path join '.git' | path exists --no-symlink) {
    # Don't let Git find the dotfiles in a parent if the project's .git is broken.
    let head = ^git -C $dir --git-dir=.git rev-parse --verify --quiet 'HEAD^{commit}' | complete
    if $head.exit_code != 0 {
      error make --unspanned {
        msg: $'No valid HEAD in ($dir). Repair the checkout or move it aside and rerun `yard setup`.'
      }
    }
    print $'The project is already in ($dir). To install its tools again, run `yard install project`.'
    return
  }
  print $'Cloning project from ($env.YARD_PROJECT_REPO) into ($dir)'
  ^git clone $env.YARD_PROJECT_REPO $dir
  install project
}

# Install the project's profiles: project and user.
#
# Sets the Nix profiles to the flakes' packages: project to yard-project of the
# project's flake, user to yard-user of the dotfiles'. If one fails, the other is
# still installed.
export def install [] {
  for-profiles install [project user] {|name|
    match $name {
      project => { install project }
      user => { install user }
    }
  }
}

# Do something for each profile, and fail at the end if any did: a mistake in
# the project's flake doesn't keep out the coding agents, which can fix it.
def for-profiles [verb: string, names: list<string>, action: closure] {
  mut failed = []
  for name in $names {
    let done = try { do $action $name; true } catch {|err|
      print --stderr $err.msg
      false
    }
    if not $done { $failed ++= [$name] }
  }
  if ($failed | is-not-empty) {
    error make --unspanned {msg: $'Failed to ($verb) ($failed | str join " and "): see above.'}
  }
}

# Install the project's locked tools.
export def "install project" [] {
  let dir = project-dir
  if not ($dir | path join 'flake.nix' | path exists) {
    error make --unspanned {msg: $'No flake.nix in ($dir).'}
  }
  install-profile project $dir
}

# Install the user's locked tools, if the dotfiles have a flake.
export def "install user" [] {
  if not ($user_flake | path join 'flake.nix' | path exists) {
    report-no-flake user $user_flake $home_dir
    return
  }
  install-profile user $user_flake
}

# Only yard update creates or changes a lock file.
def install-profile [name: string, dir: string] {
  if not ($dir | path join 'flake.lock' | path exists) {
    error make --unspanned {msg: $'No flake.lock in ($dir). Run `yard update ($name)` to create it.'}
  }
  let profile = profile-link $name
  let installable = $'($dir)#yard-($name)'
  %mkdir ($profile | path dirname)
  print $'Installing ($installable) into ($profile)'
  ^nix build --no-link --no-update-lock-file --profile $profile $installable
}

# A missing flake leaves an installed profile on PATH.
def report-no-flake [name: string, flake_dir: string, repo_dir: string] {
  if (profile-link $name | path exists) {
    print --stderr $'No flake.nix in ($flake_dir). The installed ($name) profile remains active.'
    return
  }
  let fix = if $name == 'user' and ($env.YARD_DOTFILES_REPO? | is-empty) {
    'it is optional, and comes from your dotfiles, YARD_DOTFILES_REPO'
  } else if ($repo_dir | path join '.git' | path exists) {
    'add one, as the README shows'
  } else {
    'run `yard setup`'
  }
  print --stderr $'No flake.nix in ($flake_dir), so no ($name) profile: ($fix).'
}

# Create or update the lock files of both flakes: project and user.
#
# Run `yard install` to set the profiles to them. If one fails, the other is
# still updated.
export def update [] {
  for-profiles update [project user] {|name|
    match $name {
      project => { update project }
      user => { update user }
    }
  }
}

# Create or update the project flake's lock file.
export def "update project" [] {
  if not ((project-dir) | path join 'flake.nix' | path exists) {
    report-no-flake project (project-dir) (project-dir)
    return
  }
  ^nix flake update --flake (project-dir)
  print 'Run `yard install project` to apply it, and commit flake.lock.'
}

# Create or update the dotfiles flake's lock file, for user: coding agents and tools.
export def "update user" [] {
  if not ($user_flake | path join 'flake.nix' | path exists) {
    report-no-flake user $user_flake $home_dir
    return
  }
  ^nix flake update --flake $user_flake
  print ($'
    Run `yard install user` to apply it, and commit and push
    ($user_flake | path join flake.lock).
    ' | str dedent)
}

# Show the state of this yard, and of the /nix it shares with other yards.
#
# Each part is a command of its own, which gives data to filter.
export def status [] {
  print (status yard | table)
  print 'Profiles:'
  print (status profiles | table)
  print 'Projects in /nix:'
  print (status projects | table)
  print 'Workspaces in /nix:'
  print (status workspaces | table)
}

# Show this yard: its image, project and repository.
export def "status yard" []: nothing -> record {
  let nixpkgs = %open --raw ($yard_dir | path join 'flake.lock') | from json | get nodes.nixpkgs.locked
  let flake = (project-dir) | path join 'flake.nix'
  {
    version: (image-version)
    hash: (image-hash)
    nixpkgs: $'($nixpkgs.rev | str substring 0..11), ($nixpkgs.lastModified * 1_000_000_000 | into datetime | format date '%Y-%m-%d')'
    project: $env.YARD_PROJECT_NAME
    repository: $env.YARD_PROJECT_REPO
    'project flake': (if ($flake | path exists) { $flake } else { 'none' })
    ci: ($env.CI? == 'true')
  }
}

# Show this project's profiles, with their current generations.
export def "status profiles" []: nothing -> table {
  [project user] | each {|name| profile-status $name }
}

# Show the projects in /nix, with their images and profiles.
#
# And when a running yard last used them: `yard clean` deletes those unused for
# 30 days, by default.
export def "status projects" []: nothing -> table {
  projects
}

# Show the workspaces in /nix with an environment, of every project.
export def "status workspaces" []: nothing -> table {
  workspaces
  | select project directory 'last loaded'
  | sort-by project directory
}

# A profile of this project: its current generation and when it was set.
def profile-status [name: string]: nothing -> record {
  let profile = profile-link $name
  if not ($profile | path exists --no-symlink) {
    return {profile: $name, generation: null, installed: null, 'store path': 'not installed'}
  }
  let generation = %ls --long --directory $profile | get 0.target
  let generation_link = $profile | path dirname | path join $generation
  {
    profile: $name
    generation: ($generation | parse --regex '-(?<n>\d+)-link$' | get 0.n | into int)
    installed: (%ls --long --directory $generation_link | get 0.modified)
    'store path': (%ls --long --directory $generation_link | get 0.target)
  }
}

# List the packages of the image and of both profiles, with their versions.
export def list []: nothing -> table {
  [image project user]
  | each {|profile| packages $profile | each { insert profile $profile | move profile --first } }
  | flatten
}

# List the image package's packages, with their versions.
export def "list image" []: nothing -> table {
  packages image
}

# List the project profile's packages, with their versions.
export def "list project" []: nothing -> table {
  packages project
}

# List the user profile's packages, with their versions.
export def "list user" []: nothing -> table {
  packages user
}

# List this project's workspaces' environments, with their packages.
#
# Each directory's dev shell, as direnv last loaded it: its packages, the dev
# shell's own, with their versions, a row each. `yard clean` deletes those
# whose directory is gone.
export def "list workspaces" []: nothing -> table {
  workspaces
  | where project == $env.YARD_PROJECT_NAME
  | each {|workspace|
    # nix-direnv's cached environment: nativeBuildInputs is the dev shell's
    # package list, without what the standard environment adds. None if its
    # first load failed.
    let rc = %ls $workspace.root | get name | where $it ends-with '.rc' | get 0?
    let packages = if $rc == null { [] } else {
      %open --raw $rc
      | lines
      | where $it starts-with 'nativeBuildInputs='
      | get 0? | default ''
      | parse --regex "^nativeBuildInputs='(?<paths>.*)'$"
      | get 0?.paths | default ''
      | split row ' '
      | compact --empty
      | store-packages
    }
    $packages
    | each {|package|
      {directory: $workspace.directory, 'last loaded': $workspace.'last loaded'}
      | merge $package
    }
  }
  | flatten
  | sort-by directory name
}

# The packages of the image package or of a profile: what its store path, a
# buildEnv, links to (its references), by name, version and outputs, such as
# curl's bin and man. Empty for a profile not installed yet.
def packages [profile: string]: nothing -> table {
  let link = $packages_dir | path join $profile
  if not ($link | path exists) {
    print --stderr $'No ($profile) profile yet: run `yard install ($profile)`.'
    return []
  }
  ^nix-store --query --references ($link | path expand)
  | lines
  | store-packages
}

# Store paths as packages, by name, version and outputs: one row for curl's
# bin and man.
def store-packages []: list<string> -> table {
  each { path basename | str substring 33.. | split-store-name }
  | group-by name version --to-table
  | each {|package|
    {
      name: $package.name
      version: $package.version
      outputs: ($package.items.output | compact --empty | str join ', ')
    }
  }
  | sort-by name
}

# A store path's name, without the hash, split into name, version and output
# as Nix splits it (builtins.parseDrvName): the version starts at the first
# dash not followed by a letter. An output other than out ends it, as in
# gcc-14.3.0-lib.
def split-store-name []: string -> record {
  $in
  | parse --regex '^(?<name>.*?)(?:-(?<version>[^a-zA-Z].*?))?(?:-(?<output>bin|dev|lib|man|doc|info|debug|static|terminfo))?$'
  | first
}

# Show what each install changed in both profiles, with versions.
#
# Packages added, removed or updated, and sizes. Generation by generation, as
# far back as there are generations: `yard clean` deletes those replaced more
# than 30 days ago, by default.
export def history [] {
  print-history project
  print-history user
}

# Show what each install changed in the project profile.
export def "history project" [] {
  print-history project
}

# Show what each install changed in the user profile.
export def "history user" [] {
  print-history user
}

def print-history [profile: string] {
  let link = profile-link $profile
  if not ($link | path exists) {
    print --stderr $'No ($profile) profile yet: run `yard install ($profile)`.'
    return
  }
  print $'($profile):'
  ^nix profile diff-closures --profile $link
}

# Delete what no yard uses any more from /nix, and then unused store paths.
#
# Projects no yard has used for 30 days (or --days), except this yard's own:
# their images, profiles and workspaces' environments; environments of this
# project's workspaces that are gone; and profile generations replaced longer
# ago than that, or with --old-generations however recently. A running yard
# uses its project all the time. The current generations always stay. Nix's cache
# of downloads and evaluations goes once it's over 1 GB.
export def clean [
  --days: int = 30 # Keep what was used in the last this many days
  --old-generations # Delete old generations from those days too
  --dry-run # Only show what would be deleted
] {
  # Nix takes no less, and would fail only after the roots are deleted.
  if $days < 1 { error make {msg: '--days must be at least 1'} }
  let unused_since = (date now) - ($days * 1day)
  if not $dry_run { warn-clean $old_generations }

  let deleting = if $dry_run { 'Would delete' } else { 'Deleting' }
  for project in (unused-projects $unused_since) {
    print $'($deleting) project ($project.project), last used ($project."last used")'
    if not $dry_run { %rm --recursive --permanent ($roots_dir | path join $project.project) }
  }
  for workspace in (gone-workspaces) {
    print $'($deleting) the environment of ($workspace.directory), which is gone'
    if not $dry_run { %rm --recursive --permanent $workspace.root }
  }
  let cache_size = cache-size
  if $cache_size > $max_cache_size {
    print $"($deleting) Nix's cache, ($cache_size)"
    if not $dry_run { %rm --recursive --permanent $cache_dir }
  }

  # With --dry-run, nix-collect-garbage names the old generations, and counts
  # only the store paths unused already, not those the above still keep.
  let options = if $dry_run { [--dry-run] } else { [] }
  if $old_generations {
    ^nix-collect-garbage ...$options --delete-old
  } else {
    ^nix-collect-garbage ...$options --delete-older-than $'($days)d'
  }
}

# What yard clean can delete that something still uses.
def warn-clean [old_generations: bool] {
  print --stderr ("
    If /nix is shared by other projects' yards, as the yard-nix volume is,
    this also deletes their old generations, and what only their result links
    keep.
    " | str dedent)
  if $old_generations {
    print --stderr ("
      With --old-generations, their running containers can lose programs that
      still run from an old generation, such as coding agents: restart them.
      " | str dedent)
  }
}

def cache-size []: nothing -> filesize {
  if ($cache_dir | path exists) { %du $cache_dir | get 0.apparent } else { 0b }
}

# The projects in /nix: the version and hash of the image each one's yard
# last ran, its profiles, when a yard last used it, and whether it's this
# yard's.
def projects []: nothing -> table {
  if not ($roots_dir | path exists) { return [] }
  %ls --long --all $roots_dir
  | where type == dir
  | each {|dir|
    let name = $dir.name | path basename
    let image_dir = $dir.name | path join 'image'
    let image = if ($image_dir | path exists) { %ls --long $image_dir | get --optional 0 }
    {
      project: $name
      version: (if $image != null { $image.name | path basename })
      hash: (if $image != null { $image.target | path basename | str substring 0..31 })
      profiles: (
        [project user]
        | where {|profile| $dir.name | path join $profile $profile | path exists --no-symlink }
        | str join ', '
      )
      'last used': $dir.modified
      'this yard': ($name == $env.YARD_PROJECT_NAME?)
    }
  }
  | sort-by 'last used' --reverse
}

def unused-projects [since: datetime]: nothing -> table {
  projects | where {|it| not $it.'this yard' and $it.'last used' < $since }
}

# Every workspace with an environment, of every project: its directory, read
# back from the name of its environment's root, that root, and when direnv last
# loaded it, the root's time (see direnv/direnvrc).
def workspaces []: nothing -> table {
  if not ($roots_dir | path exists) { return [] }
  glob ($roots_dir | path join '*/workspaces/*')
  | each {|root|
    {
      root: $root
      project: ($root | path dirname --num-levels 2 | path basename)
      directory: ($root | path basename | str replace --all '+' '/' | url decode)
      'last loaded': (%ls --long --directory $root | get 0.modified)
    }
  }
}

# This project's workspaces that are gone: their directory, or its .envrc.
# Other projects' are in homes this yard doesn't have.
def gone-workspaces []: nothing -> table {
  workspaces
  | where project == $env.YARD_PROJECT_NAME?
  | where {|it| not ($it.directory | path join '.envrc' | path exists) }
}
