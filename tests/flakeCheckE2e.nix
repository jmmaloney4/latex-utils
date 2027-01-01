# End-to-end check for the flake check itself (ADR 017). The fixture declares
# one entry of each outcome: a document that builds, two that read a file a Nix
# build cannot see, and a notebook. Building the report here proves that the
# first and the last pass it, which the fixtures holding a single blocked
# document never reached: the first consumer to turn the check on found the
# report script failing in silence on a document that built.
#
# The report names the blocked documents only, each with the file LaTeX read.
{
  pkgs,
  # `checks.<system>.latex` of the fixture that declares every outcome.
  report,
}:
pkgs.runCommand "check-flake-check" {} ''
  set -euo pipefail
  cat ${report}/report
  # The whole report: each blocked document, then the one file LaTeX read.
  expected="$(printf 'annexed-figure.pdf: not verified. LaTeX reads files that a Nix build cannot see:\n  fig.png\nannexed-good-bib.pdf: not verified. LaTeX reads files that a Nix build cannot see:\n  fig.png')"
  if [ "$(cat ${report}/report)" != "$expected" ]; then
    echo "the report is not exactly the two blocked documents and their file:" >&2
    exit 1
  fi
  touch $out
''
