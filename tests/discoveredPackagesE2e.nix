# End-to-end check for ADR 016: a package that a document's source loads, and
# that nothing declares, must be in that document's build.
#
# The fixture declares no extraTexPackages and loads `braket`, which is not in
# scheme-basic. The PDF must contain the marker, which the fixture typesets
# only under `\ifdefined\braket`, so the text cannot appear unless the package
# is defined.
#
# Measured both ways: with `mkDoc` back on the declared extras only, the
# document build stops on `File 'braket.sty' not found` (latexmk exits
# nonzero under -f) and this check fails with it.
{
  pkgs,
  # The document package, built through the flake module rather than by
  # calling document-processing.nix directly: the defect was in the hand-off
  # between the module's parts, so the check has to pass through all of them.
  pdf,
}:
pkgs.runCommand "check-discovered-packages-e2e" {
  nativeBuildInputs = [pkgs.poppler-utils];
} ''
  set -euo pipefail
  head -c 5 ${pdf} | grep -q '%PDF-' || { echo "output is not a PDF" >&2; exit 1; }
  pdftotext ${pdf} out.txt
  grep -q DISCOVEREDMARKER out.txt || { echo "braket did not reach the document build" >&2; cat out.txt >&2; exit 1; }
  touch $out
''
