# End-to-end check for the in-place build (ADR 017): `nix run .#<package>`
# builds a document from a working tree and reads git-annex and git-lfs
# content from the repository's object stores, without writing to the tree.
#
# The repository is made here in the shape git gives it: the file a Nix build
# cannot see, and the object under .git. The PDF must contain the image. Two
# controls, one per shape: with the object removed the build fails and names
# the fetch command, and the source directory is as it was.
#
# The program of a flake whose source path is known takes no arguments: from
# inside a checkout it finds the source below the checkout's top directory.
# That is run here too, with its controls. A relative output path, with a
# directory and a space in it, is written where the caller is, not in the
# scratch copy.
#
# Every run here starts from an empty environment: no PATH, no HOME, no locale,
# no TMPDIR. The program carries everything it runs. It used to borrow `sed`
# and `grep` from the caller's PATH, which a NixOS container's default
# directories do not have: the git-lfs pointers were never replaced, and the
# build failed with the engine's error instead of naming the fetch command.
{
  pkgs,
  # The in-place build program of a flake that declares the annexed fixture.
  program,
  # The same program of a flake whose source path is known to the module, so
  # it looks for the source by itself.
  locatedProgram,
}:
pkgs.runCommand "check-build-in-place" {
  nativeBuildInputs = [pkgs.git pkgs.poppler-utils];
} ''
  set -euo pipefail
  export HOME="$TMP/home" GIT_CONFIG_NOSYSTEM=1
  empty() { env -i "$@"; }
  repo="$TMP/repo"
  mkdir -p "$repo/docs/paper"
  git -C "$repo" init -q
  src="$repo/docs/paper"
  cp ${./fixtures/annexed-figure/main.tex} "$src/main.tex"

  # A 4x4 red PNG (73 bytes, every chunk's CRC verified when it was made), as
  # the content of an annex object and of a git-lfs object.
  printf '%s' 'iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAIAAAAmkwkpAAAAEElEQVR42mM4IScHRwzEcQCxYxBB00rMDQAAAABJRU5ErkJggg==' | base64 -d > image.png
  zeros=0000000000000000000000000000000000000000000000000000000000000000
  key="qf/K4/SHA256E-s70--$zeros.png/SHA256E-s70--$zeros.png"
  mkdir -p "$repo/.git/annex/objects/$(dirname "$key")"
  cp image.png "$repo/.git/annex/objects/$key"
  oid=2222222222222222222222222222222222222222222222222222222222222222
  mkdir -p "$repo/.git/lfs/objects/22/22"
  cp image.png "$repo/.git/lfs/objects/22/22/$oid"

  entries() {
    (cd "$src" && find . | LC_ALL=C sort)
  }
  has_image() {
    pdfimages -list "$1" | tail -n +3 | grep -q . || { echo "no image in $1" >&2; exit 1; }
  }

  # git-annex shape: a relative link into .git/annex/objects.
  ln -s "../../../.git/annex/objects/$key" "$src/fig.png"
  before="$(entries)"
  empty ${program} "$src" "$TMP/annex.pdf" > "$TMP/path"
  grep -qx "$TMP/annex.pdf" "$TMP/path" || { echo "did not print where it wrote:" >&2; cat "$TMP/path" >&2; exit 1; }
  head -c 5 "$TMP/annex.pdf" | grep -q '%PDF-'
  has_image "$TMP/annex.pdf"
  [ "$(entries)" = "$before" ] || { echo "the source directory changed:" >&2; entries >&2; exit 1; }
  [ -L "$src/fig.png" ]

  # A relative output path is relative to the directory the program is run in,
  # not to the scratch copy the build runs in, and it may contain spaces.
  elsewhere="$TMP/elsewhere"
  mkdir -p "$elsewhere"
  (cd "$elsewhere" && empty ${program} "$src" "out/my poster.pdf" > "$TMP/relative.path")
  [ "$(tail -1 "$TMP/relative.path")" = "$elsewhere/out/my poster.pdf" ] || { echo "named another path:" >&2; cat "$TMP/relative.path" >&2; exit 1; }
  has_image "$elsewhere/out/my poster.pdf"
  [ -z "$(ls -A "$elsewhere/out" | grep -v '^my poster\.pdf$')" ]

  # Control: no object to read. The build fails and the last lines name the file
  # and the command that fetches it, from the repository root.
  rm "$repo/.git/annex/objects/$key"
  if empty ${program} "$src" "$TMP/none.pdf" > "$TMP/fail.log" 2>&1; then
    echo "built a PDF without the figure's content" >&2
    exit 1
  fi
  grep -Fq 'git annex get -- "docs/paper/fig.png"' "$TMP/fail.log" || { echo "no fetch command in:" >&2; cat "$TMP/fail.log" >&2; exit 1; }

  # git-lfs shape: a pointer file whose oid names the object.
  rm "$src/fig.png"
  printf '%s\n' 'version https://git-lfs.github.com/spec/v1' "oid sha256:$oid" 'size 73' > "$src/fig.png"
  empty ${program} "$src" "$TMP/lfs.pdf" > /dev/null
  has_image "$TMP/lfs.pdf"
  head -1 "$src/fig.png" | grep -q 'git-lfs.github.com/spec/v1'

  # Control: the object is gone, so the pointer stays a pointer.
  rm "$repo/.git/lfs/objects/22/22/$oid"
  if empty ${program} "$src" "$TMP/none2.pdf" > "$TMP/fail2.log" 2>&1; then
    echo "built a PDF from a pointer" >&2
    exit 1
  fi
  grep -Fq 'git lfs pull --include="docs/paper/fig.png"' "$TMP/fail2.log" || { echo "no fetch command in:" >&2; cat "$TMP/fail2.log" >&2; exit 1; }

  # No arguments: the source is where the module knows it is below the top of
  # the checkout (fixtures/annexed-figure, as in this repository), and the PDF
  # goes to the current directory. Everything else in the checkout stays as it
  # was.
  src="$repo/fixtures/annexed-figure"
  mkdir -p "$src" "$repo/.git/annex/objects/$(dirname "$key")"
  cp image.png "$repo/.git/annex/objects/$key"
  cp ${./fixtures/annexed-figure/main.tex} "$src/main.tex"
  ln -s "../../../.git/annex/objects/$key" "$src/fig.png"
  listing() {
    (cd "$repo" && find . ! -path ./result-annexed-figure.pdf | LC_ALL=C sort)
  }
  before="$(listing)"
  (cd "$repo" && empty ${locatedProgram}) > "$TMP/located.path"
  # The path is the last line; latexmk's own output comes first.
  written="$(tail -1 "$TMP/located.path")"
  [ "$written" = "$repo/result-annexed-figure.pdf" ] || { echo "wrote to $written, not the current directory" >&2; exit 1; }
  has_image "$written"
  [ -L "$src/fig.png" ]
  [ "$(listing)" = "$before" ] || { echo "the checkout changed:" >&2; listing >&2; exit 1; }

  # Control: no object to read. The build fails and names the command that
  # fetches the file, from the repository root.
  rm "$repo/.git/annex/objects/$key"
  if (cd "$repo" && empty ${locatedProgram} > "$TMP/fail3.log" 2>&1); then
    echo "built a PDF without the figure's content" >&2
    exit 1
  fi
  grep -Fq 'git annex get -- "fixtures/annexed-figure/fig.png"' "$TMP/fail3.log" || { echo "no fetch command in:" >&2; cat "$TMP/fail3.log" >&2; exit 1; }

  # Controls: nowhere to look. Not inside a checkout, or inside one that does
  # not hold the source, the program says so and builds nothing.
  if (cd "$TMP" && empty ${locatedProgram} > "$TMP/nogit.log" 2>&1); then
    echo "built from outside a checkout" >&2
    exit 1
  fi
  grep -q 'not inside a git checkout' "$TMP/nogit.log"
  git init -q "$TMP/other"
  if (cd "$TMP/other" && empty ${locatedProgram} > "$TMP/nosource.log" 2>&1); then
    echo "built from a checkout without the source" >&2
    exit 1
  fi
  grep -q 'no source directory at' "$TMP/nosource.log"
  [ -z "$(ls -A "$TMP/other" | grep -v '^\.git$')" ]

  touch $out
''
