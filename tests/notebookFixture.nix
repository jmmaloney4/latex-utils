# Builds a real executed MyST notebook (ADR 015, task 4) and asserts the output
# contract plus what the fixture exists to exercise:
#
#   - `$out` is one regular file starting with `%PDF` (not a directory);
#   - the trailer /ID is deterministic: the module-built package and a package
#     built independently through the flake-less `mkMystPdfDocument` (different
#     derivation, different build time) are byte-identical;
#   - a matplotlib figure made it into the PDF;
#   - a `hide-input` cell kept its output and dropped its source;
#   - a caption-less table built WITHOUT a `\newcounter{none}` in the notebook
#     body, which only works because of latex-utils' nbconvert template.
#
# This check is also the drift guard for the nbconvert TeX slice
# (lib/nbconvertTexPackages.nix): a template that starts needing a package the
# slice lacks fails here with a missing-.sty error.
{
  pkgs,
  lib,
  fromModule,
}: let
  src = ./fixtures/notebook/fixture.md;
  mkMystPdfDocument = import ../lib/mkMystPdfDocument.nix {inherit pkgs lib;};
  fromLib = mkMystPdfDocument {
    name = "notebook-fixture-lib";
    inherit src;
  };
in
  pkgs.runCommand "check-notebook-fixture" {
    nativeBuildInputs = [pkgs.qpdf pkgs.diffutils pkgs.poppler-utils pkgs.gnugrep];
  } ''
    set -euo pipefail

    for pdf in ${fromModule} ${fromLib}; do
      if [ ! -f "$pdf" ]; then
        echo "output is not a regular file: $pdf" >&2
        exit 1
      fi
      if [ "$(head -c 4 "$pdf")" != "%PDF" ]; then
        echo "output does not start with %PDF: $pdf" >&2
        exit 1
      fi
      qpdf --check "$pdf"
      grep -qa '/ID *\[' "$pdf"
    done

    if ! cmp ${fromModule} ${fromLib}; then
      echo "notebook PDF builds are not bit-reproducible (trailer /ID?)" >&2
      exit 1
    fi

    # The fixture must not work around the template defect itself.
    if grep -q 'newcounter' ${src}; then
      echo "fixture carries \\newcounter: it would not prove the template" >&2
      exit 1
    fi

    pdftotext ${fromModule} text.txt
    pdfimages -list ${fromModule} > images.txt
    [ "$(tail -n +3 images.txt | wc -l)" -ge 1 ] \
      || { echo "no figure in the PDF" >&2; cat images.txt >&2; exit 1; }
    grep -q 'SHOWN_INPUT_SENTINEL' text.txt
    grep -q 'HIDDEN_OUTPUT_SENTINEL' text.txt
    if grep -q 'HIDDEN_INPUT_SENTINEL' text.txt; then
      echo "hide-input cell source leaked into the PDF" >&2
      exit 1
    fi
    grep -q 'alpha' text.txt
    grep -q 'beta' text.txt

    touch $out
  ''
