# End-to-end check for ADR 016: a package that a document's source loads, and
# that nothing declares, must be in that document's build.
#
# The fixture declares no extraTexPackages and loads `braket`, which is not in
# scheme-basic. The PDF must contain the text that only `\braket` typesets.
# latexmk runs with -f, so the text is asserted rather than the exit code.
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
