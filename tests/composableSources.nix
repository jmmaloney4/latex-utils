{
  pkgs,
  lib,
  ...
}: let
  moduleDocSrc = pkgs.writeTextDir "generated/jack-maloney/main.tex" ''
    \documentclass{cavinslegal}
    \begin{document}
    Shared template document
    \end{document}
  '';

  sharedTemplateSrc = pkgs.writeTextDir "templates/cavinslegal.cls" ''
    \NeedsTeXFormat{LaTeX2e}
    \ProvidesClass{cavinslegal}[2026/09/12 Shared legal class]
    \LoadClass{article}
    \usepackage{xcolor}
  '';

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

  testAdditionalSourcesComposeDocumentSrc = {
    expr =
      lib.hasInfix "TEXINPUTS" additionalSourcesDrv.buildPhase
      && lib.hasInfix (builtins.unsafeDiscardStringContext "${sharedTemplateSrc}") additionalSourcesDrv.buildPhase;
    expected = true;
  };

  testCommonAdditionalSourcesComposeDocumentSrc = {
    expr =
      lib.hasInfix "TEXINPUTS" commonSourcesDrv.buildPhase
      && lib.hasInfix (builtins.unsafeDiscardStringContext "${sharedTemplateSrc}") commonSourcesDrv.buildPhase;
    expected = true;
  };

  # bibtex/biber resolve .bib through BIBINPUTS and .bst through BSTINPUTS,
  # not TEXINPUTS, so shared bibliographies need the roots there too.
  testSharedSourcesReachBibAndBstSearchPaths = {
    expr = builtins.all (var: lib.hasInfix var commonSourcesDrv.buildPhase) ["TEXINPUTS" "BIBINPUTS" "BSTINPUTS"];
    expected = true;
  };

  testNestedBibliographyOnlyDirectoryIsSearched = {
    expr =
      lib.hasInfix
      (builtins.unsafeDiscardStringContext "${sharedBibliographySrc}/bibliography/refs")
      nestedBibliographyDrv.buildPhase;
    expected = true;
  };

  testDocumentAdditionalSourcesPrecedeCommonSources = {
    expr = let
      buildPhaseParts = lib.splitString (builtins.unsafeDiscardStringContext "${documentOverrideSrc}") precedenceDrv.buildPhase;
      shared = builtins.unsafeDiscardStringContext "${sharedTemplateSrc}";
    in
      # The override root appears several times (its root and subdirectories,
      # in both branches of the kpathsea export loop), so check that the shared template is absent
      # before the first occurrence and present after it.
      builtins.length buildPhaseParts
      > 1
      && !(lib.hasInfix shared (builtins.head buildPhaseParts))
      && lib.hasInfix shared (lib.concatStrings (builtins.tail buildPhaseParts));
    expected = true;
  };
}
