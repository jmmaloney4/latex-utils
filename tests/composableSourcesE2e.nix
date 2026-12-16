# End-to-end check for composable shared sources (#25, #97).
#
# The document's src and its shared root are separate Nix paths, as in a
# consumer flake (`src = ./documents/x; additionalSources = [./templates];`).
# The shared class sits in a nested directory, and so does the .bib. The PDF
# must contain the class's marker text, which proves TEXINPUTS found the .cls,
# and the bibliography entry's title, which proves BIBINPUTS found the .bib
# (the title is brace-protected in the .bib, because the plain style lowercases titles).
# latexmk runs with -f, so a missing citation would not fail the build on its
# own; that is why the text is asserted. Unit tests cannot cover this: the
# sandboxed nix-unit check cannot build a PDF, so tests/composableSources.nix
# asserts on the search-path strings only.
{
  pkgs,
  lib,
}: let
  processing = import ../modules/latex-utils/document-processing.nix {
    inherit pkgs lib;
    documents = [doc];
    notebooks = [];
    moduleExtraTexPackages = [];
    moduleCommonAdditionalSources = [./fixtures/composable-sources/shared];
  };
  doc = {
    name = "composable-sources-e2e";
    src = ./fixtures/composable-sources/document;
    workingDirectory = ".";
    inputFile = "main.tex";
  };
  pdf = (processing.mkDoc (builtins.head processing.processedDocuments)).build;
in
  pkgs.runCommand "check-composable-sources-e2e" {
    nativeBuildInputs = [pkgs.poppler-utils];
  } ''
    set -euo pipefail
    pdftotext ${pdf} out.txt
    grep -q SHAREDCLASSMARKER out.txt || { echo "shared class not resolved via TEXINPUTS" >&2; cat out.txt >&2; exit 1; }
    grep -q SHAREDBIBMARKER out.txt || { echo "shared bibliography not resolved via BIBINPUTS" >&2; cat out.txt >&2; exit 1; }
    touch $out
  ''
