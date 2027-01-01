# The helpers that say which files LaTeX read and what stands in for them
# (ADR 017), on written logs and files.
#
# The engine's own error lines are covered end to end by checks annexed-figure,
# lfs-pointer, flake-check and blocked-with-other-errors. A written log covers
# what one run cannot produce at once: a name with a space, a name without its
# extension, a file that is simply misspelt. What is decided in "record" mode is
# decided by a second run's exit status, not by reading the first run's log.
{pkgs}:
pkgs.runCommand "check-unavailable-sources" {} ''
  set -euo pipefail
  source ${../lib/unavailableSources.sh}
  cd "$TMP"
  export LC_ALL=C

  # A link that resolves, an annex-shaped link that dangles, a link that dangles
  # for another reason, a git-lfs pointer whose name has a space, and a file too
  # large to be opened for a pointer check.
  mkdir -p sub
  : > sub/real.txt
  ln -s real.txt sub/good.png
  ln -s ../../../.git/annex/objects/x/KEY/KEY fig.png
  ln -s /nowhere/at/all other.txt
  printf '%s\n' 'version https://git-lfs.github.com/spec/v1' 'oid sha256:3333' 'size 70' > "SST seasonal.png"
  head -c 5000 /dev/zero > big.bin

  same() {
    if [ "$2" != "$3" ]; then
      echo "FAIL $1" >&2
      echo "  got:" >&2; printf '%s\n' "$2" | sed 's/^/    /' >&2
      echo "  expected:" >&2; printf '%s\n' "$3" | sed 's/^/    /' >&2
      exit 1
    fi
  }

  list="$(latex_utils_unavailable)"
  same "unavailable lists links that dangle and pointer files" "$list" \
    "$(printf '%s\n' 'SST seasonal.png' fig.png other.txt)"

  printf '%s\n' \
    "! Package luatex.def Error: File \`fig.png' not found: using draft setting." \
    "! Emergency stop." > log1
  asked="$(latex_utils_asked_for log1 "$list")"
  same "an annex link, as luatex reports it" "$asked" fig.png
  same "the error lines, without the line that only announces the stop" "$(latex_utils_error_lines log1)" \
    "! Package luatex.def Error: File \`fig.png' not found: using draft setting."

  printf '%s\n' \
    "! error:  (file SST seasonal.png) (readpng): internal error" \
    "!  ==> Fatal error occurred, no output PDF file produced!" > log2
  asked="$(latex_utils_asked_for log2 "$list")"
  same "a pointer read as an image, with a space in its name" "$asked" "SST seasonal.png"
  same "the fatal-error line is left out too" "$(latex_utils_error_lines log2)" \
    "! error:  (file SST seasonal.png) (readpng): internal error"

  printf '%s\n' \
    "! LaTeX Error: File \`fig' not found." \
    "! LaTeX Error: File \`nope.png' not found." \
    "Missing character: There is no 1 (U+0031) in font nullfont!" > log3
  asked="$(latex_utils_asked_for log3 "$list")"
  same "a name given without its extension" "$asked" fig.png
  same "a misspelt file is still an error line; a warning line is not one" "$(latex_utils_error_lines log3)" \
    "$(printf '%s\n' '! LaTeX Error: File `fig'"'"' not found.' '! LaTeX Error: File `nope.png'"'"' not found.')"

  printf '%s\n' '! error:  (file big.bin) (readpdf): internal error' > log4
  same "an error about a file whose content is present asks for nothing" "$(latex_utils_asked_for log4 "$list")" ""
  : > empty.log
  same "a log with no error line" "$(latex_utils_error_lines empty.log)" ""
  same "a log that does not exist is no error either" "$(latex_utils_error_lines no-such.log)" ""

  # A source with no pointer file at all is the ordinary case. The pointer
  # search then finds nothing and its grep exits 1; under pipefail, as in a
  # build, that ended the listing before it could return anything.
  mkdir -p nolfs
  (cd nolfs && ln -s /nowhere/at/all a.png && same "a source with no pointer file" "$(latex_utils_unavailable)" a.png)

  # The stand-ins. An image gets the blank image whatever its extension, and
  # whatever the case of it; a PDF gets a blank page; anything else gets an
  # empty file. A dangling link is replaced, not written through.
  standIns=${../lib/stand-ins}
  mkdir -p si/sub
  ln -s ../../../.git/annex/objects/x/KEY/KEY si/Photo.JPG
  ln -s ../../../.git/annex/objects/x/KEY/KEY si/sub/diag.pdf
  printf '%s\n' 'version https://git-lfs.github.com/spec/v1' 'oid sha256:4444' 'size 70' > "si/a figure.png"
  : > si/extra.tex
  latex_utils_stand_in "$standIns" si/Photo.JPG
  latex_utils_stand_in "$standIns" si/sub/diag.pdf
  latex_utils_stand_in "$standIns" "si/a figure.png"
  latex_utils_stand_in "$standIns" si/extra.tex
  latex_utils_stand_in "$standIns" si/README
  [ -f si/Photo.JPG ] && [ ! -L si/Photo.JPG ] || { echo "the dangling link is still a link" >&2; exit 1; }
  cmp si/Photo.JPG "$standIns/blank.png" && cmp "si/a figure.png" "$standIns/blank.png" \
    || { echo "an image did not get the blank image" >&2; exit 1; }
  cmp si/sub/diag.pdf "$standIns/blank.pdf" || { echo "a PDF did not get the blank page" >&2; exit 1; }
  [ ! -s si/extra.tex ] && [ ! -s si/README ] || { echo "a text file did not get an empty stand-in" >&2; exit 1; }
  head -c 5 si/sub/diag.pdf | grep -q '%PDF-'

  touch $out
''
