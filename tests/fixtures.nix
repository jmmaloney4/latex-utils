# tests/fixtures.nix
#
# Shared, evaluated-once flake-parts fixtures for the integration tests.
#
# Interface: `import ./fixtures.nix {inherit pkgs system inputs;}` returns
#
#   harness       outputs of the `tests/flake.nix` harness flake
#                 (no documents, VS Code integration on)
#   withDocument       outputs of a flake that declares one document, `test.pdf`
#   withNotebook       outputs of a flake that declares one notebook, `notebook-fixture.pdf`
#   withDiscoveredOnly outputs of a flake that declares one document, `discovered-only.pdf`,
#                      which loads a TeX package it does not declare
#   withAnnexedFigure  outputs of a flake that declares one document, `annexed-figure.pdf`,
#                      with a figure git-annex stores; its flake check is on (ADR 017)
#   withLfsPointer     the same for `lfs-pointer.pdf`, whose figure is a git-lfs pointer
#   withFlakeCheck     the flake check over a document that builds, two that read a file
#                      a Nix build cannot see, and a notebook
#   withReservedAppName outputs of a flake that declares `vscode-settings-custom.pdf`, a name
#                      the module keeps for its own app; refused at evaluation
#   withAnnexedFigureLocated the same document in a flake whose source path is known,
#                      so its in-place build finds the source in the checkout
#   withAnnexedFigureAtRoot the same document in a flake whose own directory is the
#                      source (`src = ./.`, as in the template)
#   mkFixtureAs        `self: moduleConfig: outputs` -- like mkFixture, for a `self` the test supplies
#   mkFixture          `moduleConfig: outputs` -- for a test that genuinely needs a
#                      bespoke flake-parts configuration; every call is a fresh
#                      `mkFlake` evaluation, so prefer one of the shared fixtures
#
# The attrset is built ONCE (in the root flake's `nix-unit.tests`) and passed
# to every integration test as `fixtures`. Nix evaluates each value lazily and
# at most once per attrset, so every test that reads `fixtures.harness` shares
# one `mkFlake` evaluation, and a fixture nobody reads costs nothing. Tests must
# not construct their own fixture by importing ./flake.nix or calling
# `flake-parts.lib.mkFlake` directly -- that is exactly the per-file
# re-evaluation this file exists to prevent (jmmaloney4/latex-utils#36).
#
# Pure/unit tests do not take `fixtures` and never touch this file.
{
  pkgs,
  system,
  inputs,
}: let
  resolvedInputs = {inherit (inputs) nixpkgs flake-parts;};

  harnessFlake = import ./flake.nix;

  # What a fixture's `self` is unless a test supplies another: the harness
  # flake, with resolved inputs and no source path, so no document has a
  # location in a checkout.
  harnessSelf = harnessFlake // {inputs = resolvedInputs;};

  minimalTexSrc = pkgs.writeTextDir "main.tex" ''
    \documentclass{article}
    \usepackage{amsmath}
    \begin{document}
    Hello, world!
    \end{document}
  '';

  # The notebook the notebook fixture builds (tests/notebookFixture.nix).
  fixtureNotebook = ./fixtures/notebook/fixture.md;

  # Evaluate a flake-parts configuration against the resolved inputs, for the
  # `self` the caller supplies. `self.inputs` must hold resolved flake objects:
  # the raw `self` from `import ./flake.nix` carries URL-string inputs, which
  # crash flake-parts when it computes `inputs'`.
  mkFixtureAs = self: moduleConfig:
    inputs.flake-parts.lib.mkFlake {
      inherit self;
      inputs = resolvedInputs;
    }
    moduleConfig;

  # The same for a `self` with no source path.
  mkFixture = moduleConfig: mkFixtureAs harnessSelf moduleConfig;
in {
  inherit mkFixture;

  harness = harnessFlake.outputs {
    self = harnessFlake;
    inherit (inputs) nixpkgs flake-parts latex-utils;
    inherit system;
  };

  withDocument = mkFixture {
    systems = [system];
    imports = [../modules/latex-utils.nix];
    latex-utils.documents = [
      {
        name = "test.pdf";
        src = minimalTexSrc;
      }
    ];
  };

  # One notebook, `notebook-fixture`. The check in tests/notebookFixture.nix
  # builds its package.
  withNotebook = mkFixture {
    systems = [system];
    imports = [../modules/latex-utils.nix];
    latex-utils.notebooks = [
      {
        name = "notebook-fixture.pdf";
        src = fixtureNotebook;
      }
    ];
  };

  # One LaTeX document that declares no TeX packages and loads `braket` from
  # its source. The check in tests/discoveredPackagesE2e.nix builds its package
  # (ADR 016).
  withDiscoveredOnly = mkFixture {
    systems = [system];
    imports = [../modules/latex-utils.nix];
    latex-utils.documents = [
      {
        name = "discovered-only.pdf";
        src = ./fixtures/discovered-packages;
      }
    ];
  };

  # One LaTeX document with a figure stored by git-annex, which a Nix build
  # cannot see. The flake check is on: tests/annexedFigureE2e.nix builds it,
  # and tests/buildInPlaceE2e.nix runs its app (ADR 017).
  withAnnexedFigure = mkFixture {
    systems = [system];
    imports = [../modules/latex-utils.nix];
    latex-utils.flakeCheck = true;
    latex-utils.documents = [
      {
        name = "annexed-figure.pdf";
        src = ./fixtures/annexed-figure;
      }
    ];
  };

  # The same with a git-lfs pointer for the figure, which fails in the engine
  # differently. tests/lfsPointerE2e.nix builds its flake check.
  withLfsPointer = mkFixture {
    systems = [system];
    imports = [../modules/latex-utils.nix];
    latex-utils.flakeCheck = true;
    latex-utils.documents = [
      {
        name = "lfs-pointer.pdf";
        src = ./fixtures/lfs-pointer;
      }
    ];
  };

  # The flake check over one entry of each outcome: a document that builds, two
  # that read a file a Nix build cannot see (one of them with a sound
  # bibliography as well), and a notebook. The check succeeds and names only the
  # two blocked documents. tests/flakeCheckE2e.nix builds it (ADR 017). Its
  # builds are those of withDocument, withAnnexedFigure, withAnnexedGoodBib and
  # withNotebook.
  withFlakeCheck = mkFixture {
    systems = [system];
    imports = [../modules/latex-utils.nix];
    latex-utils.flakeCheck = true;
    latex-utils.documents = [
      {
        name = "test.pdf";
        src = minimalTexSrc;
      }
      {
        name = "annexed-figure.pdf";
        src = ./fixtures/annexed-figure;
      }
      {
        name = "annexed-good-bib.pdf";
        src = ./fixtures/annexed-good-bib;
      }
    ];
    latex-utils.notebooks = [
      {
        name = "notebook-fixture.pdf";
        src = fixtureNotebook;
      }
    ];
  };

  # A document whose name is the module's own app's name (ADR 017).
  withReservedAppName = mkFixture {
    systems = [system];
    imports = [../modules/latex-utils.nix];
    latex-utils.documents = [
      {
        name = "vscode-settings-custom.pdf";
        src = ./fixtures/annexed-figure;
      }
    ];
  };

  # The same document as withAnnexedFigure, in a flake whose source path is
  # known, as a real flake's is: this directory stands in for its root. The
  # in-place build then finds the source in the checkout by itself.
  # tests/unavailableSources.nix reads where it will look, and the check
  # build-in-place runs its program with no arguments.
  withAnnexedFigureLocated = mkFixtureAs (harnessSelf // {outPath = toString ./.;}) {
    systems = [system];
    imports = [../modules/latex-utils.nix];
    latex-utils.documents = [
      {
        name = "annexed-figure.pdf";
        src = ./fixtures/annexed-figure;
      }
    ];
  };

  # The same document in a flake whose own directory is the source, which is
  # what `src = ./.` gives: the template's shape. Here that directory stands in
  # for the flake's root, so the source is located at ".". tests/unavailableSources.nix
  # reads the location, and the check build-in-place runs its program with no
  # arguments from the top of a checkout.
  withAnnexedFigureAtRoot = mkFixtureAs (harnessSelf // {outPath = toString ./fixtures/annexed-figure;}) {
    systems = [system];
    imports = [../modules/latex-utils.nix];
    latex-utils.documents = [
      {
        name = "annexed-figure.pdf";
        src = ./fixtures/annexed-figure;
      }
    ];
  };
}
