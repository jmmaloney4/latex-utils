# A package that a document's sources load must reach that document's build.
#
# Regression test for ADR 016. `document-processing.nix` computes discovered
# packages for every document, but `mkDoc` used to hand `mkLatexPdfDocument`
# only the declared extras. Since ADR 014 the builder skips its own scan when
# it is given pre-normalized packages, so a document whose only source for a
# package was its `\usepackage` line failed with "File not found", while the
# unified environment, which does include discovered packages, built it.
#
# These tests go through the module code to the derivation, because the defect
# was in that hand-off. A test that re-implements the module's merge with
# `discovered` mocked to `{}` cannot see it.
{
  pkgs,
  lib,
}: let
  # Package discovery reads this at evaluation time, so it is a checked-in
  # path, not a writeTextDir derivation: reading a derivation's output is
  # import-from-derivation, which the nix-unit sandbox cannot build.
  src = ./fixtures/discovered-packages;

  documents = [
    {
      name = "discovered-only.pdf";
      inherit src;
      extraTexPackages = [];
    }
    {
      name = "discovered-and-declared.pdf";
      inherit src;
      extraTexPackages = ["paralist"];
    }
  ];

  processing = import ../modules/latex-utils/document-processing.nix {
    inherit pkgs lib documents;
    moduleExtraTexPackages = [];
    notebooks = [];
  };

  byName = name: builtins.head (lib.filter (p: p.doc.name == name) processing.processedDocuments);

  # The TeX Live environment is the build input that knows which TeX Live
  # packages it was asked for; `includedTeXPackages` lists them by `pname`.
  included = processed: let
    drv = (processing.mkDoc processed).build;
    texEnv = lib.findFirst (d: (d.passthru or {}) ? includedTeXPackages) null drv.nativeBuildInputs;
  in
    map (p: p.pname) texEnv.passthru.includedTeXPackages;

  discoveredOnly = byName "discovered-only.pdf";
  discoveredAndDeclared = byName "discovered-and-declared.pdf";
in {
  testDiscoveryFoundTheFixturePackage = {
    expr = discoveredOnly.discovered ? braket;
    expected = true;
  };

  testProcessedRecordCarriesDiscoveredPackages = {
    expr = discoveredOnly.packages ? braket;
    expected = true;
  };

  testDocumentBuildIncludesDiscoveredPackage = {
    expr = builtins.elem "braket" (included discoveredOnly);
    expected = true;
  };

  # Control: a package nothing in this document loads is not pulled in, so the
  # assertion above is not satisfied by "the environment holds everything".
  testUnloadedPackageIsNotIncluded = {
    expr = builtins.elem "pgf" (included discoveredOnly);
    expected = false;
  };

  # A declared extra and a discovered package reach the build together.
  testDeclaredAndDiscoveredPackagesAreBothIncluded = {
    expr = map (n: builtins.elem n (included discoveredAndDeclared)) ["braket" "paralist"];
    expected = [true true];
  };
}
