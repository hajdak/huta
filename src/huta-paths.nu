# What the huta scripts share, huta-image, huta-start and huta: paths, and the
# names in them. Only that: a change here reruns `huta-image provision` when
# the image is built.
#
# Interactive sessions load this and huta.nu after the user's config, whose
# aliases and commands would replace the ones used here. So those people often
# replace have a sigil: % for Nu's own, such as %ls, and ^ for programs.

export const home_dir = '/home/dev'
export const work_dir = $home_dir | path join 'work'
export const user_flake = $home_dir | path join '.config/huta'

# Everything huta adds to the image, in one place to look at.
export const huta_dir = '/huta'

# Links to what a huta's tools come from: the image package, and the project's
# profiles, project and user. At the same path in every huta, so PATH doesn't
# depend on the project: the image is the same for every project, which is
# named only when its container starts. Outside /nix, which every huta shares,
# and outside home, a volume.
export const packages_dir = $huta_dir | path join 'packages'

# The image package, everything the image is made of, Nu included, but Nix,
# which is in /huta/bin: a link to its store path, which has the image's hash.
export const image_link = $packages_dir | path join 'image'

# Everything huta keeps in /nix, which every project's huta shares, in one
# place to look at: a directory for each project, whose time says when a huta
# last used it. Deleting something here lets the next collection delete what
# only it kept. Under Nix's profiles directory, where Nix finds roots at any
# depth, and nix-collect-garbage old generations.
#
# A project's directory has:
# - image/: a link to the store path of the image its huta runs, named after
#   the image's version. The entrypoint copies the image package into /nix (see
#   Containerfile), and `huta-start entrypoint` makes the link;
# - project/ and user/: its profiles, each with its generations. In
#   directories of their own, as deleting a generation sets the time of the
#   directory it's in;
# - workspaces/: the cache and GC roots of the environment of each workspace,
#   a directory with an .envrc (see direnv/direnvrc).
export const roots_dir = '/nix/var/nix/profiles/huta'

# The version of this huta's image, such as 1.2.3, or dev for a local build.
export def image-version []: nothing -> string {
  %open --raw /etc/os-release | from dotenv | get VERSION_ID
}

export def image-hash []: nothing -> string {
  image-store-path | path basename | str substring 0..31
}

export def image-store-path []: nothing -> string {
  %ls --long --directory $image_link | get 0.target
}

export def project-dir []: nothing -> string {
  $work_dir | path join $env.HUTA_PROJECT_NAME
}

export def project-roots-dir []: nothing -> string {
  $roots_dir | path join $env.HUTA_PROJECT_NAME
}

# The link to the current generation. `huta status projects` also looks
# in other projects' directories.
export def profile-link [name: string, --root: string]: nothing -> string {
  $root | default { project-roots-dir } | path join $name $name
}
