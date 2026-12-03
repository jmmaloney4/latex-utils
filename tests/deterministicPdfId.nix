# Regression check for #58: two independent builds of the same document must
# be byte-identical (the trailer /ID used to differ by wall clock).
#
# The two documents are separate derivations (different names, hence different
# build times and store paths) so each runs the full latexmk build on its own;
# a single derivation compared against itself would prove nothing. Without the
# qpdf /ID normalization step in mkLatexPdfDocument's installPhase this check
# fails with a differing `/ID`.
{
  pkgs,
  lib,
}: let
  mkLatexPdfDocument = import ../lib/mkLatexPdfDocument.nix {inherit pkgs lib;};
  mk = name:
    mkLatexPdfDocument {
      inherit name;
      src = ./fixtures/deterministic-pdf-id;
    };
  a = mk "deterministic-pdf-id-a";
  b = mk "deterministic-pdf-id-b";
in
  pkgs.runCommand "check-deterministic-pdf-id" {
    nativeBuildInputs = [pkgs.qpdf pkgs.diffutils];
  } ''
    set -euo pipefail
    qpdf --check ${a}
    qpdf --check ${b}
    grep -qa '/ID *\[' ${a}
    if ! cmp ${a} ${b}; then
      echo "PDF builds are not bit-reproducible (trailer /ID?):" >&2
      grep -a '/ID' ${a} ${b} >&2 || true
      exit 1
    fi
    touch $out
  ''
