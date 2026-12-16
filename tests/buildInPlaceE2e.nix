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
#
# Two in-place runs give the same bytes, and for a document that reads no such
# file the bytes are the store build's: the build takes its date from
# SOURCE_DATE_EPOCH and its clock from TZ, as a store build does, unless the
# caller sets them. With only the first, the same instant is written in the
# machine's zone (`D:19791231180000-06'00'` where the store build writes
# `D:19800101000000Z`).
#
# Last, the source is the checkout itself, as for `src = ./.` in the template:
# the program finds it at the top of the checkout, and names a file to fetch
# from the repository root.
{
  pkgs,
  # The in-place build program of a flake that declares the annexed fixture.
  program,
  # The same program of a flake whose source path is known to the module, so
  # it looks for the source by itself.
  locatedProgram,
  # The same program of a flake whose own directory is the source (`src = ./.`,
  # as in the template).
  rootProgram,
  # A document that reads no such file: its source, its in-place program, and
  # the PDF of its store build.
  plainSource,
  plainProgram,
  plainPdf,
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

  # Two in-place runs give the same bytes.
  empty ${program} "$src" "$TMP/again.pdf" > /dev/null
  cmp "$TMP/annex.pdf" "$TMP/again.pdf" || { echo "two in-place runs gave different bytes" >&2; exit 1; }

  # A document that reads no such file: the in-place build gives the store
  # build's bytes. A caller who sets SOURCE_DATE_EPOCH gets another date.
  plain="$TMP/plain"
  mkdir -p "$plain"
  cp ${plainSource}/main.tex "$plain/main.tex"
  empty ${plainProgram} "$plain" "$TMP/plain.pdf" > /dev/null
  cmp "$TMP/plain.pdf" ${plainPdf} || { echo "the in-place build differs from the store build" >&2; exit 1; }
  env -i SOURCE_DATE_EPOCH=1000000000 ${plainProgram} "$plain" "$TMP/dated.pdf" > /dev/null
  if cmp -s "$TMP/plain.pdf" "$TMP/dated.pdf"; then
    echo "SOURCE_DATE_EPOCH changed nothing" >&2
    exit 1
  fi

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

  # The source is the checkout itself, as for `src = ./.`. The program finds it
  # at the top of the checkout, and a file to fetch is named from the
  # repository root: no leading slash.
  # `.git` is left out of the copy: a source that is a repository's own
  # directory would copy its whole object store otherwise. A file there that
  # cannot be read makes the copy fail if it is attempted.
  atRoot="$TMP/at-root"
  mkdir -p "$atRoot"
  git -C "$atRoot" init -q
  mkdir -p "$atRoot/.git/annex/objects/$(dirname "$key")" "$atRoot/.git/unreadable"
  cp image.png "$atRoot/.git/annex/objects/$key"
  : > "$atRoot/.git/unreadable/x"
  chmod 000 "$atRoot/.git/unreadable/x"
  cp ${./fixtures/annexed-figure/main.tex} "$atRoot/main.tex"
  ln -s ".git/annex/objects/$key" "$atRoot/fig.png"
  mkdir -p "$atRoot/sub"
  printf '%s\n' 'subdirectory' > "$atRoot/sub/note.txt"
  (cd "$atRoot" && empty ${rootProgram}) > "$TMP/root.path"
  written="$(tail -1 "$TMP/root.path")"
  [ "$written" = "$atRoot/result-annexed-figure.pdf" ] || { echo "wrote to $written, not the top of the checkout" >&2; exit 1; }
  has_image "$written"
  [ -L "$atRoot/fig.png" ]

  # Controls: no object to read. The command names the file from the root.
  rm "$atRoot/.git/annex/objects/$key"
  if (cd "$atRoot" && empty ${rootProgram} > "$TMP/fail4.log" 2>&1); then
    echo "built a PDF without the figure's content" >&2
    exit 1
  fi
  grep -Fq 'git annex get -- "fig.png"' "$TMP/fail4.log" || { echo "no fetch command from the root:" >&2; cat "$TMP/fail4.log" >&2; exit 1; }
  if grep -Fq 'get -- "/' "$TMP/fail4.log"; then
    echo "the fetch command names an absolute path:" >&2
    grep -F 'get --' "$TMP/fail4.log" >&2
    exit 1
  fi
  rm "$atRoot/fig.png"
  printf '%s\n' 'version https://git-lfs.github.com/spec/v1' "oid sha256:$oid" 'size 73' > "$atRoot/fig.png"
  if (cd "$atRoot" && empty ${rootProgram} > "$TMP/fail5.log" 2>&1); then
    echo "built a PDF from a pointer" >&2
    exit 1
  fi
  grep -Fq 'git lfs pull --include="fig.png"' "$TMP/fail5.log" || { echo "no fetch command from the root:" >&2; cat "$TMP/fail5.log" >&2; exit 1; }

  touch $out
''
