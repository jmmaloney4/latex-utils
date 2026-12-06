{
  pkgs,
  lib,
  ...
}: let
  # Package discovery reads these at evaluation time, so they are checked-in
  # paths, not writeTextDir derivations: reading a derivation's output is
  # import-from-derivation, which the offline nix-unit sandbox (#4) cannot
  # build. Roots that are only rendered into strings stay derivations below.
  moduleDocSrc = ./fixtures/composable-sources-unit/doc;
  sharedTemplateSrc = ./fixtures/composable-sources-unit/templates;

  documentOverrideSrc = pkgs.writeTextDir "overrides/cavinslegal.cls" ''
    \NeedsTeXFormat{LaTeX2e}
    \ProvidesClass{cavinslegal}[2026/09/12 Document override class]
    \LoadClass{article}
  '';

  # A shared bibliography whose only file sits in a nested directory with no
  # .tex/.cls beside it: that directory must still reach the kpathsea paths.
  sharedBibliographySrc = pkgs.writeTextDir "bibliography/refs/shared.bib" ''
    @misc{shared, title = {Shared entry}}
  '';

  mkProcessing = {
    documents,
    moduleCommonAdditionalSources ? [],
  }:
    import ../modules/latex-utils/document-processing.nix {
      inherit pkgs lib documents moduleCommonAdditionalSources;
      moduleExtraTexPackages = [];
      notebooks = [];
    };

  docWithAdditionalSources = {
    name = "agreement.pdf";
    src = moduleDocSrc;
    workingDirectory = "generated/jack-maloney";
    inputFile = "main.tex";
    additionalSources = [sharedTemplateSrc];
  };

  docWithCommonSources = {
    name = "common-agreement.pdf";
    src = moduleDocSrc;
    workingDirectory = "generated/jack-maloney";
    inputFile = "main.tex";
  };

  additionalSourcesProcessing = mkProcessing {
    documents = [docWithAdditionalSources];
  };

  commonSourcesProcessing = mkProcessing {
    documents = [docWithCommonSources];
    moduleCommonAdditionalSources = [sharedTemplateSrc];
  };

  precedenceProcessing = mkProcessing {
    documents = [
      (docWithAdditionalSources
        // {
          additionalSources = [documentOverrideSrc];
        })
    ];
    moduleCommonAdditionalSources = [sharedTemplateSrc];
  };

  nestedBibliographyProcessing = mkProcessing {
    documents = [docWithCommonSources];
    moduleCommonAdditionalSources = [sharedBibliographySrc];
  };
  nestedBibliographyDrv = nestedBibliographyProcessing.mkDoc docWithCommonSources;

  mkLatexPdfDocument = pkgs.callPackage ../lib/mkLatexPdfDocument.nix {};
  pathRootDrv = mkLatexPdfDocument {
    name = "path-root.pdf";
    src = moduleDocSrc;
    _additionalTexInputs = [./fixtures/composable-sources/shared];
  };

  additionalSourcesDoc = builtins.head additionalSourcesProcessing.processedDocuments;
  additionalSourcesDrv = additionalSourcesProcessing.mkDoc docWithAdditionalSources;
  commonSourcesDoc = builtins.head commonSourcesProcessing.processedDocuments;
  commonSourcesDrv = commonSourcesProcessing.mkDoc docWithCommonSources;
  precedenceDrv = precedenceProcessing.mkDoc (
    docWithAdditionalSources
    // {
      additionalSources = [documentOverrideSrc];
    }
  );
in {
  testAdditionalSourcesAreScannedForPackages = {
    expr = additionalSourcesDoc.discovered ? xcolor;
    expected = true;
  };

  testCommonAdditionalSourcesAreScannedForPackages = {
    expr = commonSourcesDoc.discovered ? xcolor;
    expected = true;
  };

  # The roots reach the derivation as one ordered list, so the tests below
  # assert on that list instead of searching buildPhase text.
  testAdditionalSourcesReachBuild = {
    expr = map builtins.unsafeDiscardStringContext additionalSourcesDrv.additionalTexInputs;
    expected = [(builtins.unsafeDiscardStringContext "${sharedTemplateSrc}")];
  };

  testCommonAdditionalSourcesReachBuild = {
    expr = map builtins.unsafeDiscardStringContext commonSourcesDrv.additionalTexInputs;
    expected = [(builtins.unsafeDiscardStringContext "${sharedTemplateSrc}")];
  };

  # bibtex/biber resolve .bib through BIBINPUTS and .bst through BSTINPUTS,
  # not TEXINPUTS, so shared bibliographies need the roots there too.
  testSharedSourcesReachBibAndBstSearchPaths = {
    expr = builtins.all (var: lib.hasInfix var commonSourcesDrv.buildPhase) ["TEXINPUTS" "BIBINPUTS" "BSTINPUTS"];
    expected = true;
  };

  # A root goes on the search paths as `root//`, so kpathsea searches every
  # directory below it, including directories that hold only a .bib.
  testSharedRootIsSearchedRecursively = {
    expr = lib.hasInfix "${builtins.unsafeDiscardStringContext "${sharedBibliographySrc}"}//" nestedBibliographyDrv.buildPhase;
    expected = true;
  };

  testDocumentAdditionalSourcesPrecedeCommonSources = {
    expr = map builtins.unsafeDiscardStringContext precedenceDrv.additionalTexInputs;
    expected = map builtins.unsafeDiscardStringContext ["${documentOverrideSrc}" "${sharedTemplateSrc}"];
  };

  # The sandbox defect this guards against: `toString ./templates` yields the
  # path with no store context, so the build never depends on it. A Nix path
  # root must become a store path that carries context.
  testPathRootBecomesStorePathWithContext = {
    expr = let
      root = builtins.head pathRootDrv.additionalTexInputs;
    in
      builtins.hasContext root && lib.hasPrefix builtins.storeDir root;
    expected = true;
  };

  # A plain string would type-check as a path and then fail inside the
  # sandbox, so it is refused when the document is evaluated.
  testContextlessStringRootIsRefused = {
    expr =
      (builtins.tryEval (builtins.deepSeq
        (mkLatexPdfDocument {
          name = "refused.pdf";
          src = moduleDocSrc;
          _additionalTexInputs = ["/nonexistent/latex-utils-shared"];
        }).additionalTexInputs
        true)).success;
    expected = false;
  };
}
