# The helpers that say which files LaTeX read and whether anything else went
# wrong (ADR 017), on written logs.
#
# The engine's own error lines are covered end to end by checks annexed-figure
# and lfs-pointer. A written log covers what one run cannot produce at once: a
# name with a space, a name without its extension, a file that is simply
# misspelt, and an error the missing content did not cause.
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
  same "a line that only announces the stop is not another error" "$(latex_utils_other_errors log1 "$asked")" ""

  printf '%s\n' \
    "! error:  (file SST seasonal.png) (readpng): internal error" \
    "!  ==> Fatal error occurred, no output PDF file produced!" > log2
  asked="$(latex_utils_asked_for log2 "$list")"
  same "a pointer read as an image, with a space in its name" "$asked" "SST seasonal.png"
  same "the fatal-error line is not another error either" "$(latex_utils_other_errors log2 "$asked")" ""

  printf '%s\n' \
    "! LaTeX Error: File \`fig' not found." \
    "! LaTeX Error: File \`nope.png' not found." \
    "! Undefined control sequence." \
    "Missing character: There is no 1 (U+0031) in font nullfont!" > log3
  asked="$(latex_utils_asked_for log3 "$list")"
  same "a name given without its extension" "$asked" fig.png
  same "a misspelt file and a real error are reported; a warning line is not" \
    "$(latex_utils_other_errors log3 "$asked")" \
    "$(printf '%s\n' '! LaTeX Error: File `nope.png'"'"' not found.' '! Undefined control sequence.')"

  printf '%s\n' '! error:  (file big.bin) (readpdf): internal error' > log4
  asked="$(latex_utils_asked_for log4 "$list")"
  same "an error about a file whose content is present" "$asked" ""
  same "… is not explained by the missing files" "$(latex_utils_other_errors log4 "$asked")" \
    '! error:  (file big.bin) (readpdf): internal error'

  # A source with no pointer file at all is the ordinary case. The pointer
  # search then finds nothing and its grep exits 1; under pipefail, as in a
  # build, that ended the listing before it could return anything.
  mkdir -p nolfs
  cd nolfs
  ln -s /nowhere/at/all a.png
  same "a source with no pointer file" "$(latex_utils_unavailable)" a.png
  cd "$TMP"

  touch $out
''
