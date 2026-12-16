# Tests for `latex-utils.notebooks` (ADR 015): option wiring, package naming,
# the eval-time refusals, and unified-env membership.
#
# Pure eval. Nothing is built and no notebook source is realized (ADR 014: the
# Linux sandbox cannot read sources at eval time), so these tests inspect
# attribute names and derivation names only. The notebook BUILD is
# checks.notebook-fixture (tests/notebookFixture.nix).
{
  pkgs,
  lib,
  system,
  fixtures,
  ...
}: let
  types = import ../modules/latex-utils/types.nix {inherit lib;};

  nb = name: {
    inherit name;
    src = ./fixtures/notebook/fixture.md;
    pythonPackages = ps: [ps.numpy ps.scipy ps.matplotlib ps.pandas];
    hideInputTags = ["hide-input"];
    extraTexPackages = [];
  };
  doc = name: {
    inherit name;
    src = ./.;
    inputFile = "main.tex";
    workingDirectory = ".";
    extraTexPackages = [];
  };

  processing = notebooks:
    import ../modules/latex-utils/document-processing.nix {
      inherit pkgs lib notebooks;
      documents = [];
      moduleExtraTexPackages = [];
    };

  # outputs.nix with fake builders, so no TeX Live or Python derivation is
  # instantiated beyond the unified env the module always creates.
  outputs = {
    documents ? [],
    notebooks ? [],
  }: let
    p = import ../modules/latex-utils/document-processing.nix {
      inherit pkgs lib documents notebooks;
      moduleExtraTexPackages = [];
    };
    t = import ../modules/latex-utils/tex-environment.nix {
      inherit pkgs lib;
      inherit (p) unifiedAdditionalPackages;
    };
    v = import ../modules/latex-utils/vscode-integration.nix {
      inherit pkgs lib documents;
      moduleExtraTexPackages = [];
      inherit (t) unifiedTexEnv ltexLsWrapped unifiedTexShell latexmkWrapper;
    };
    # Like the real builders: `mkDoc` gets a processed-document record and
    # returns its builds, `mkNotebook` gets the notebook itself.
    fakeDoc = processed: {
      build = pkgs.runCommand processed.doc.name {} "echo ${processed.doc.name} > $out";
      check = pkgs.runCommand "check-${processed.doc.name}" {} "echo ${processed.doc.name} > $out";
    };
    fakeNotebook = nb: pkgs.runCommand nb.name {} "echo ${nb.name} > $out";
  in
    import ../modules/latex-utils/outputs.nix {
      config.latex-utils.vscodeShell = v.latexUtilsVSCodeFragment;
      inherit lib pkgs notebooks;
      processedDocuments = p.processedDocuments;
      enableVSCode = false;
      flakeCheck = false;
      mkDoc = fakeDoc;
      mkNotebook = fakeNotebook;
      unifiedPackages = t.unifiedPackages;
      unifiedTexShell = t.unifiedTexShell;
      vscodeIntegration = v.vscodeIntegration;
      latexUtilsVSCodeFragment = v.latexUtilsVSCodeFragment;
      vscodeSettingsCustomApp = v.vscodeSettingsCustomApp;
    };

  # `throw` is catchable by tryEval; forcing the attribute names forces the
  # combined, validated entry list.
  refused = args: !(builtins.tryEval (builtins.attrNames (outputs args).packages)).success;

  mixed = outputs {
    documents = [(doc "paper.pdf")];
    notebooks = [(nb "homework.pdf") (nb "bare-name")];
  };

  fx = fixtures.withNotebook.packages.${system};

  # Evaluate the option type on its own to read defaults.
  defaults =
    (lib.evalModules {
      modules = [
        {
          options.notebooks = lib.mkOption {
            type = lib.types.listOf types.notebookType;
            default = [];
          };
          config.notebooks = [
            {
              name = "n.pdf";
              src = ./fixtures/notebook/fixture.md;
            }
          ];
        }
      ];
    }).config.notebooks;
  default0 = builtins.head defaults;
in {
  # --- option wiring (through the real flake-parts module) ---

  testNotebookOptionProducesPackage = {
    expr = fx ? "notebook-fixture" && lib.isDerivation fx.notebook-fixture;
    expected = true;
  };

  testNotebookPackageNameKeepsPdfSuffix = {
    expr = fx.notebook-fixture.name;
    expected = "notebook-fixture.pdf";
  };

  testNotebookOnlyFlakeHasDocumentsAggregateAndDefault = {
    expr = fx ? documents && fx ? default && fx.default.name == "notebook-fixture.pdf";
    expected = true;
  };

  # --- option defaults ---

  testNotebookDefaultHideInputTags = {
    expr = default0.hideInputTags;
    expected = ["hide-input"];
  };

  testNotebookDefaultExtraTexPackages = {
    expr = default0.extraTexPackages;
    expected = [];
  };

  testNotebookDefaultPythonPackages = {
    expr = map (p: p.pname) (default0.pythonPackages pkgs.python3Packages);
    expected = ["numpy" "scipy" "matplotlib" "pandas"];
  };

  # A notebook cannot carry LaTeX-only fields (separate submodule types).
  testNotebookRejectsInputFile = {
    expr =
      (builtins.tryEval (builtins.deepSeq
        (lib.evalModules {
          modules = [
            {
              options.notebooks = lib.mkOption {
                type = lib.types.listOf types.notebookType;
              };
              config.notebooks = [
                {
                  name = "n.pdf";
                  src = ./fixtures/notebook/fixture.md;
                  inputFile = "main.tex";
                }
              ];
            }
          ];
        }).config.notebooks
        null)).success;
    expected = false;
  };

  # --- package naming over the combined list ---

  testPackageNamesStripPdfAcrossKinds = {
    expr = lib.sort lib.lessThan (builtins.filter (n: builtins.elem n ["paper" "homework" "bare-name"]) (builtins.attrNames mixed.packages));
    expected = ["bare-name" "homework" "paper"];
  };

  testLatexDocumentComesFirstSoItStaysDefault = {
    expr = mixed.packages.default.name;
    expected = "paper.pdf";
  };

  testNotebookOnlyDefaultIsFirstNotebook = {
    expr = (outputs {notebooks = [(nb "a.pdf") (nb "b.pdf")];}).packages.default.name;
    expected = "a.pdf";
  };

  testNoEntriesNoDefaultNoAggregate = {
    expr = let
      o = outputs {};
    in
      o.packages ? default || o.packages ? documents;
    expected = false;
  };

  # --- refusals at evaluation time ---

  testCollisionBetweenTwoNotebooksRefused = {
    expr = refused {notebooks = [(nb "x.pdf") (nb "x")];};
    expected = true;
  };

  testCollisionBetweenDocumentAndNotebookRefused = {
    expr = refused {
      documents = [(doc "x.pdf")];
      notebooks = [(nb "x.pdf")];
    };
    expected = true;
  };

  # Silently keeping the last entry used to be the behaviour for LaTeX
  # documents too.
  testCollisionBetweenTwoLatexDocumentsRefused = {
    expr = refused {documents = [(doc "x.pdf") (doc "x.pdf")];};
    expected = true;
  };

  testDistinctNamesAreNotRefused = {
    expr = refused {
      documents = [(doc "a.pdf")];
      notebooks = [(nb "b.pdf")];
    };
    expected = false;
  };

  # A name the module uses for its own package would otherwise be silently
  # shadowed by the `//` merge in `packages`.
  testNotebookNamedAfterReservedPackageRefused = {
    expr = refused {notebooks = [(nb "texlive")];};
    expected = true;
  };

  testDocumentNamedAfterReservedPackageRefused = {
    expr = refused {documents = [(doc "documents.pdf")];};
    expected = true;
  };

  # The flake-less export (lib/default.nix) passes latex-utils' own attrset as
  # `lib`; the builder must still evaluate (it uses nixpkgs lib from pkgs).
  testFlakeLessLibExportEvaluates = {
    expr =
      ((import ../lib {inherit pkgs;}).mkMystPdfDocument {
        name = "flake-less";
        src = ./fixtures/notebook/fixture.md;
      })
      .name;
    expected = "flake-less.pdf";
  };

  testNonMarkdownNotebookSrcRefused = {
    expr = refused {notebooks = [((nb "x.pdf") // {src = ./notebooks.nix;})];};
    expected = true;
  };

  # --- unified env gains the nbconvert slice iff notebooks are declared ---

  testUnifiedEnvHasNoSliceWithoutNotebooks = {
    expr = let
      u = (processing []).unifiedAdditionalPackages;
    in
      builtins.any (n: u ? ${n}) ["tcolorbox" "adjustbox" "xetex" "pdfcol"];
    expected = false;
  };

  testUnifiedEnvHasSliceWithNotebooks = {
    expr = let
      u = (processing [(nb "x.pdf")]).unifiedAdditionalPackages;
    in
      builtins.all (n: u ? ${n}) ["tcolorbox" "adjustbox" "xetex" "pdfcol" "lm-math" "ulem"];
    expected = true;
  };

  testNotebookExtraTexPackagesJoinUnifiedEnv = {
    expr = let
      u = (processing [((nb "x.pdf") // {extraTexPackages = ["mathtools"];})]).unifiedAdditionalPackages;
    in
      u ? mathtools;
    expected = true;
  };
}
