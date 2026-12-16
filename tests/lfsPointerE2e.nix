# End-to-end check for ADR 017: a document whose figure is a git-lfs pointer
# fails differently from an annex link (the engine tries to read the pointer as
# an image and stops without a PDF), and the check must treat it the same way.
#
# The error line the builder matches here is the second shape it knows,
# `! error:  (file fig.png) (readpng): internal error`, followed by the line
# that announces the fatal error. Both were measured on the fixture.
{
  pkgs,
  # `checks.<system>.latex` of a flake that declares the fixture document.
  report,
}:
pkgs.runCommand "check-lfs-pointer" {} ''
  set -euo pipefail
  grep -q '^lfs-pointer\.pdf: not verified\. LaTeX reads files that a Nix build cannot see:$' ${report}/report \
    || { echo "the report does not name the document:" >&2; cat ${report}/report >&2; exit 1; }
  grep -q '^  fig\.png$' ${report}/report \
    || { echo "the report does not name fig.png:" >&2; cat ${report}/report >&2; exit 1; }
  touch $out
''
