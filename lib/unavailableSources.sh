# latex-utils: source files whose content a Nix build cannot see.
#
# A Nix build gets a copy of `src`, and git keeps the content of some files
# outside the tracked tree. Two systems do that, in two shapes:
#
#   git-annex  the file is a symlink into .git/annex/objects. The copy keeps
#              the link, which then points at nothing.
#   git-lfs    the file is a short pointer (text) when its content was not
#              fetched. The copy holds the pointer, not the image.
#
# Whether that matters is only known after TeX has run. A document may carry
# such a file and never read it (a leftover image, or one guarded with
# \IfFileExists), so "the source holds one" is not a reason to refuse the
# build. These helpers list the files and then read the engine's own log to see
# which ones it asked for. They are plain shell so a check can exercise them
# with a written log; the builder sources this file.

# Print, sorted and one per line, the paths under the current directory whose
# content is not there: symlinks whose target does not exist, and git-lfs
# pointer files. Paths are relative to the directory, which is also how TeX
# names files; run it where TeX runs.
latex_utils_unavailable() {
  {
    find . -type l ! -exec test -e {} \; -print
    # A pointer is about 130 bytes. The bound is in bytes on purpose: `-size
    # -1k` rounds up to whole KiB, so it matches only empty files. `grep`
    # exits 1 when no file is a pointer, which is the ordinary case; a build
    # runs with pipefail, so that must not become this function's status.
    find . -type f -size -4096c -exec grep -lE '^version https://git-lfs\.github\.com/spec/v1' {} + || true
  } | sed 's|^\./||' | LC_ALL=C sort
}

# The file an error line blames, or "" when it blames none. Both engines
# report a file they could not read on a line of its own, which starts with
# "! ", and each names the file in one of two shapes:
#
#   ! LaTeX Error: File `fig.png' not found.
#   ! Package luatex.def Error: File `fig/fig.png' not found: using draft setting.
#   ! error:  (file fig.png) (readpng): internal error
#
# The name is found with index() rather than a regular expression because the
# closing quote arrives as a variable: an awk program is single-quoted in the
# shell, and `missing` is shared by the two functions below.

# Print the entries of "$2" (the output of latex_utils_unavailable) that the TeX
# log "$1" reports, one per line. TeX may name a file by a path or bare, and
# may leave off the extension, so an entry matches on its full relative path,
# then on its name, then on its stem.
latex_utils_asked_for() {
  awk -v q="'" -v list="$2" '
    function missing(line,   m, s, e) {
      if (substr(line, 1, 2) != "! ") return ""
      m = index(line, "File `")
      if (m > 0) {
        s = m + 6
        e = index(substr(line, s), q " not found")
        if (e > 0) return substr(line, s, e - 1)
      }
      m = index(line, "(file ")
      if (m > 0) {
        s = m + 6
        e = index(substr(line, s), ")")
        if (e > 0) return substr(line, s, e - 1)
      }
      return ""
    }
    function remember(path,  base, stem) {
      if (path in full) return
      full[path] = 1
      base = path; sub(/.*\//, "", base)
      if (!(base in byBase)) byBase[base] = path
      stem = base; sub(/\.[^./]*$/, "", stem)
      if (stem != base && !(stem in byStem)) byStem[stem] = path
    }
    BEGIN {
      n = split(list, paths, "\n")
      for (i = 1; i <= n; i++) if (paths[i] != "") remember(paths[i])
    }
    {
      x = missing($0)
      if (x == "") next
      if (x in full) { asked[x] = 1; next }
      name = x; sub(/.*\//, "", name)
      if (name in byBase) { asked[byBase[name]] = 1; next }
      if (x in byStem) { asked[byStem[x]] = 1; next }
    }
    END { for (x in asked) print x }
  ' "$1" | LC_ALL=C sort
}

# Print the error lines ("! ...") of TeX log "$1" that are neither errors about
# the files of "$2" (the output of latex_utils_asked_for) nor the lines that
# only announce the run stopped. Empty output means every error is about a file
# from outside the build's copy. An error about anything else, a misspelt file
# name for instance, is printed: it is a real error that the missing content
# did not cause.
latex_utils_other_errors() {
  awk -v q="'" -v list="$2" '
    function missing(line,   m, s, e) {
      m = index(line, "File `")
      if (m > 0) {
        s = m + 6
        e = index(substr(line, s), q " not found")
        if (e > 0) return substr(line, s, e - 1)
      }
      m = index(line, "(file ")
      if (m > 0) {
        s = m + 6
        e = index(substr(line, s), ")")
        if (e > 0) return substr(line, s, e - 1)
      }
      return ""
    }
    BEGIN {
      n = split(list, paths, "\n")
      for (i = 1; i <= n; i++) if (paths[i] != "") {
        name = paths[i]; sub(/.*\//, "", name)
        asked[name] = 1
        stem = name; sub(/\.[^./]*$/, "", stem)
        if (stem != name) asked[stem] = 1
      }
    }
    /^! / {
      if ($0 == "! Emergency stop.") next
      if ($0 ~ /^! +==> *Fatal error occurred, no output PDF file produced!$/) next
      x = missing($0)
      if (x != "") {
        name = x; sub(/.*\//, "", name)
        if (name in asked) next
      }
      print
    }' "$1"
}
