# End-to-end check for ADR 017: a document whose figure git-annex stores must
# not fail the flake check, and the check must say what it could not verify.
#
# The fixture holds two annex-style links. LaTeX reads one of them and not the
# other, so this also pins that a file LaTeX does not read is left out of the
# report. It goes through the module to the builder and the engine: the error
# line the builder matches is the engine's own.
#
# Measured with the check back on the package build (`check = build`): the
# package build fails on `fig.png` and this check fails with it.
{
  pkgs,
  # `checks.<system>.latex` of a flake that declares the fixture document.
  report,
}:
pkgs.runCommand "check-annexed-figure" {} ''
  set -euo pipefail
  grep -q '^annexed-figure\.pdf: not verified\. LaTeX reads files that a Nix build cannot see:$' ${report}/report \
    || { echo "the report does not name the document:" >&2; cat ${report}/report >&2; exit 1; }
  grep -q '^  fig\.png$' ${report}/report \
    || { echo "the report does not name fig.png:" >&2; cat ${report}/report >&2; exit 1; }
  if grep -q unused ${report}/report; then
    echo "a file LaTeX did not read is in the report:" >&2
    cat ${report}/report >&2
    exit 1
  fi
  touch $out
''
