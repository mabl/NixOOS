# The licence files of a package, taken from its source, as share/licenses/<name>/: for packages that do not install
# them. Paths are below the top of the source; a file is installed under its base name. A file that is a link in the
# source (glib's and U-Boot's COPYING) is installed as the file the link names. The image carries every licence text
# of what is in it (as OOS's image does). Only the named files are unpacked, so a large source (GCC, glibc, Linux)
# costs little.
#   files    every one must be there
#   anyOf    alternative names of one text: the ones there are installed, at least one must be
#   notices  source files whose licence stands in their first comment (with the copyright lines it asks to keep):
#            that comment is installed as <base name>.notice
{
  lib,
  runCommand,
  xz,
  bzip2,
}:
{
  name,
  package,
  files ? [ ],
  anyOf ? [ ],
  notices ? [ ],
}:
assert lib.assertMsg (
  files != [ ] || anyOf != [ ] || notices != [ ]
) "license-files: ${name} names no licence file";
runCommand "${name}-license"
  {
    nativeBuildInputs = [
      xz
      bzip2
    ];
    # whose licence this is (system.build.inventory)
    passthru = { inherit package; };
  }
  ''
    mkdir -p src $out/share/licenses/${name}
    s=${package.src}
    # one path of the source into src/, as it is there (a link stays a link)
    fetch() {
      if [ -d "$s" ]; then
        if [ -e "$s/$1" ] || [ -L "$s/$1" ]; then
          mkdir -p "src/$(dirname "$1")"
          cp -P "$s/$1" "src/$1"
        fi
      else
        # the top directory of the tarball, whatever it is called
        tar -xf "$s" -C src --strip-components=1 --wildcards --no-wildcards-match-slash "*/$1" 2>/dev/null || true
      fi
    }
    # the path of the file a source path names (through links within the source); fails if there is none
    resolve() {
      local p=$1 hops=0
      fetch "$p"
      while [ -L "src/$p" ]; do
        p=$(realpath -m --relative-to=src "src/$(dirname "$p")/$(readlink "src/$p")")
        case $p in
          ../* | /*) echo "licence file $1 of ${name} is a link out of its source" >&2; return 1 ;;
        esac
        hops=$((hops + 1))
        [ $hops -le 8 ] || { echo "licence file $1 of ${name}: too many links" >&2; return 1; }
        fetch "$p"
      done
      [ -f "src/$p" ] || return 1
      echo "$p"
    }
    install1() {
      local d=$out/share/licenses/${name}/$2
      [ ! -e "$d" ] || { echo "two licence files of ${name} named $2"; exit 1; }
      cp "src/$1" "$d"
    }
    for f in ${lib.escapeShellArgs files}; do
      p=$(resolve "$f") || { echo "licence file $f of ${name} is not in its source"; exit 1; }
      install1 "$p" "$(basename "$f")"
    done
    ${lib.optionalString (anyOf != [ ]) ''
      found=0
      for f in ${lib.escapeShellArgs anyOf}; do
        p=$(resolve "$f") || continue
        install1 "$p" "$(basename "$f")"
        found=1
      done
      [ $found = 1 ] || { echo "no licence file of ${name} found (one of: ${toString anyOf})"; exit 1; }
    ''}
    for f in ${lib.escapeShellArgs notices}; do
      p=$(resolve "$f") || { echo "source file $f of ${name} is not in its source"; exit 1; }
      d=$out/share/licenses/${name}/$(basename "$f").notice
      [ ! -e "$d" ] || { echo "two notices of ${name} named $(basename "$f")"; exit 1; }
      # up to the end of the first comment
      sed '/\*\//q' "src/$p" > "$d"
      grep -qi copyright "$d" || { echo "the first comment of $f (${name}) holds no copyright notice"; exit 1; }
    done
  ''
