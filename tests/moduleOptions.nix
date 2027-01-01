# Tests for module-level options: flakeCheck, enableVSCode, engine, documentsPackage
#
# These tests import submodules directly (no flake harness) and verify option wiring
# without building any derivations. Pure eval only.
{
  pkgs,
  lib,
  ...
}: let
  types = import ../modules/latex-utils/types.nix {inherit lib;};
  optionsModule = import ../modules/latex-utils/options.nix {
    inherit lib types;
    flake-parts-lib = {
      mkPerSystemOption = x: x;
    };
  };

  evalLatexUtils = module:
    lib.evalModules {
      modules = [
        optionsModule
        module
      ];
    };

  # Import the three submodules with the given configuration
  mkModuleOutputs = {
    documents ? [],
    moduleExtraTexPackages ? [],
    moduleCommonAdditionalSources ? [],
    engine ? "lualatex",
  }: let
    documentProcessing = import ../modules/latex-utils/document-processing.nix {
      inherit pkgs lib documents moduleExtraTexPackages moduleCommonAdditionalSources engine;
      notebooks = [];
    };

    texEnvironment = import ../modules/latex-utils/tex-environment.nix {
      inherit pkgs lib engine;
      inherit (documentProcessing) unifiedAdditionalPackages;
    };

    vscodeIntegration = import ../modules/latex-utils/vscode-integration.nix {
      inherit pkgs lib documents moduleExtraTexPackages engine;
      inherit (texEnvironment) unifiedTexEnv ltexLsWrapped unifiedTexShell latexmkWrapper;
    };
  in {
    inherit documentProcessing texEnvironment vscodeIntegration;
  };

  # Default config (empty documents, no extra packages, lualatex)
  defaultOutputs = mkModuleOutputs {};

  # Fake builders that don't try to build anything. Like the real ones,
  # `mkDoc` gets a processed-document record and returns its builds, and
  # `mkNotebook` gets the notebook itself.
  fakeMkDoc = processed: {
    build = pkgs.runCommand "${processed.doc.name}" {} "echo ${processed.doc.name} > $out";
    check = pkgs.runCommand "check-${processed.doc.name}" {} "echo ${processed.doc.name} > $out";
  };
  fakeMkNotebook = nb: pkgs.runCommand "${nb.name}" {} "echo ${nb.name} > $out";

  # Call outputs.nix with a fake config that provides config.latex-utils.vscodeShell
  mkOutputs = {
    documents ? [],
    enableVSCode ? true,
    flakeCheck ? false,
  }: let
    mods = mkModuleOutputs {inherit documents;};
    fakeConfig = {
      latex-utils = {
        vscodeShell = mods.vscodeIntegration.latexUtilsVSCodeFragment;
      };
    };
  in
    import ../modules/latex-utils/outputs.nix {
      config = fakeConfig;
      inherit lib pkgs enableVSCode flakeCheck;
      processedDocuments = mods.documentProcessing.processedDocuments;
      notebooks = [];
      mkDoc = fakeMkDoc;
      mkNotebook = fakeMkNotebook;
      unifiedPackages = mods.texEnvironment.unifiedPackages;
      unifiedTexShell = mods.texEnvironment.unifiedTexShell;
      vscodeIntegration = mods.vscodeIntegration.vscodeIntegration;
      latexUtilsVSCodeFragment = mods.vscodeIntegration.latexUtilsVSCodeFragment;
      vscodeSettingsCustomApp = mods.vscodeIntegration.vscodeSettingsCustomApp;
    };

  # Outputs with default config
  defaultOut = mkOutputs {};

  # Outputs with flakeCheck enabled
  flakeCheckOut = mkOutputs {flakeCheck = true;};

  # Outputs with VSCode disabled
  noVSCodeOut = mkOutputs {enableVSCode = false;};

  # Outputs with one document
  oneDocOut = mkOutputs {
    documents = [
      {
        name = "thesis.pdf";
        src = ./..;
      }
    ];
  };

  # Outputs with two documents
  twoDocOut = mkOutputs {
    documents = [
      {
        name = "first.pdf";
        src = ./..;
      }
      {
        name = "second.pdf";
        src = ./..;
      }
    ];
  };

  moduleSharedSource = pkgs.writeTextDir "module-shared/templates/cavinslegal.cls" ''
    \NeedsTeXFormat{LaTeX2e}
  '';

  documentSharedSource = pkgs.writeTextDir "document-shared/bib/shared/shared.bib" ''
    @book{shared, title = {Shared Source}}
  '';

  docWithComposedSources = {
    name = "shared.pdf";
    src = ./..;
    additionalSources = [documentSharedSource];
  };

  composedSourceOutputs = mkModuleOutputs {
    documents = [docWithComposedSources];
    moduleCommonAdditionalSources = [moduleSharedSource];
  };

  composedSourceDrv =
    (composedSourceOutputs.documentProcessing.mkDoc (
      builtins.head composedSourceOutputs.documentProcessing.processedDocuments
    )).build;
in {
  # --- flakeCheck option ---

  testFlakeCheckDefaultDisabled = {
    expr = defaultOut.checks or {};
    expected = {};
  };

  testFlakeCheckEnabledProducesCheck = {
    expr = builtins.hasAttr "latex" flakeCheckOut.checks;
    expected = true;
  };

  testFlakeCheckProducedIsDerivation = {
    expr = lib.isDerivation flakeCheckOut.checks.latex;
    expected = true;
  };

  # --- enableVSCode option ---

  testEnableVSCodeTrueProducesDevShell = {
    expr =
      defaultOut.devShells ? "latex-utils"
      && lib.isDerivation defaultOut.devShells."latex-utils";
    expected = true;
  };

  testEnableVSCodeFalseSkipsDevShell = {
    expr = noVSCodeOut.devShells or {};
    expected = {};
  };

  # --- documentsPackage aggregation ---

  testDocumentsPackageSkippedWhenEmpty = {
    expr = defaultOut.packages ? "documents";
    expected = false;
  };

  testDocumentsPackagePresentWhenDocsExist = {
    expr =
      oneDocOut.packages ? "documents"
      && lib.isDerivation oneDocOut.packages.documents;
    expected = true;
  };

  testDefaultPackageIsFirstDocument = {
    expr = twoDocOut.packages.default.name or "";
    expected = "first.pdf";
  };

  testPerDocumentPackagesExist = {
    expr =
      twoDocOut.packages ? "first"
      && twoDocOut.packages ? "second"
      && lib.isDerivation twoDocOut.packages.first
      && lib.isDerivation twoDocOut.packages.second;
    expected = true;
  };

  # --- apps output ---

  testAppsIncludeVSCodeSettingsCustom = {
    expr =
      defaultOut.apps ? "vscode-settings-custom"
      && defaultOut.apps.vscode-settings-custom.type or "" == "app";
    expected = true;
  };

  # --- latex-utils config output (per-system) ---

  testLatexUtilsConfigHasUnifiedTexShell = {
    expr =
      defaultOut.latex-utils ? "unifiedTexShell"
      && lib.isDerivation defaultOut.latex-utils.unifiedTexShell;
    expected = true;
  };

  testLatexUtilsConfigHasVscodeShell = {
    expr =
      defaultOut.latex-utils ? "vscodeShell"
      && lib.isDerivation defaultOut.latex-utils.vscodeShell;
    expected = true;
  };

  # --- unifiedPackages always present ---

  testUnifiedPackagesPresentWithoutDocs = {
    expr =
      defaultOut.packages ? "texlive"
      && defaultOut.packages ? "latexmk"
      && defaultOut.packages ? "latexindent";
    expected = true;
  };

  # --- engine wiring (verify wrapper script text contains engine flag) ---
  # NOTE: We use .text on the derivation to read the script content without
  # forcing realization (builtins.readFile would fail in the Nix sandbox).

  testXelatexEnginePropagatesToWrapper = let
    xelatexOutputs = mkModuleOutputs {engine = "xelatex";};
    wrapper = xelatexOutputs.texEnvironment.latexmkWrapper;
  in {
    expr = lib.hasInfix "xelatex" wrapper.text;
    expected = true;
  };

  testPdflatexEnginePropagatesToWrapper = let
    pdflatexOutputs = mkModuleOutputs {engine = "pdflatex";};
    wrapper = pdflatexOutputs.texEnvironment.latexmkWrapper;
  in {
    expr = lib.hasInfix "pdflatex" wrapper.text;
    expected = true;
  };

  # Nested quotes around -pdflatex make latexmk treat the whole command as
  # argv[0] (`sh: /nix/store/.../lualatex -interaction=...: No such file`).
  # Needle is `"-pdflatex='` (the buggy DEFAULT_ARGS form). A trailing `"`
  # after the inner `'` never appears in the wrapper, so that needle is vacuous.
  testNestedQuoteNeedleMatchesBuggyForm = {
    expr = lib.hasInfix "\"-pdflatex='" ''"-pdflatex='/nix/store/fake/bin/lualatex %O %S'"'';
    expected = true;
  };

  testEngineFlagNotNestedQuotedInWrapper = {
    expr = lib.hasInfix "\"-pdflatex='" defaultOutputs.texEnvironment.latexmkWrapper.text;
    expected = false;
  };

  testEngineFlagIsSingleQuotedArrayElement = {
    expr = lib.hasInfix "'-pdflatex=" defaultOutputs.texEnvironment.latexmkWrapper.text;
    expected = true;
  };

  testLatexmkOptsEscapesEngineFlag = {
    expr = lib.hasInfix "'-pdflatex=" defaultOutputs.texEnvironment.unifiedTexShell.shellHook;
    expected = true;
  };

  testDocumentAdditionalSourcesStructure = {
    expr = let
      evaluated = evalLatexUtils {
        latex-utils.documents = [
          {
            name = "mydoc.pdf";
            src = ./..;
            additionalSources = [./tests];
          }
        ];
      };
    in
      (builtins.head evaluated.config.latex-utils.documents).additionalSources == [./tests];
    expected = true;
  };

  # nixpkgs' types.path is pathWith { absolute = true; }: it accepts any
  # string-like value whose string form is absolute, which includes a
  # derivation (its outPath). This test pins that, so generated or fetched
  # shared roots stay usable through the module options.
  testDocumentAdditionalSourcesAcceptDerivation = {
    expr = let
      root = pkgs.writeTextDir "generated-templates/generated.cls" "";
      evaluated = evalLatexUtils {
        latex-utils.documents = [
          {
            name = "mydoc.pdf";
            src = ./..;
            additionalSources = [root];
          }
        ];
      };
    in
      map toString (builtins.head evaluated.config.latex-utils.documents).additionalSources == [(toString root)];
    expected = true;
  };

  testModuleCommonAdditionalSourcesStructure = {
    expr =
      (evalLatexUtils {
        latex-utils = {
          commonAdditionalSources = [./..];
          documents = [];
        };
      }).config.latex-utils.commonAdditionalSources
      == [./..];
    expected = true;
  };

  testDocumentAdditionalSourcesDefaultFromModule = {
    expr = let
      evaluated = evalLatexUtils {
        latex-utils.documents = [
          {
            name = "mydoc.pdf";
            src = ./..;
          }
        ];
      };
    in
      (builtins.head evaluated.config.latex-utils.documents).additionalSources == [];
    expected = true;
  };

  testCommonAndDocumentAdditionalSourcesPropagateToBuild = {
    expr = map builtins.unsafeDiscardStringContext composedSourceDrv.additionalTexInputs;
    expected = map builtins.unsafeDiscardStringContext ["${documentSharedSource}" "${moduleSharedSource}"];
  };
}
