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

  minimalTexSrc = pkgs.writeTextDir "main.tex" ''
    \documentclass{article}
    \usepackage{amsmath}
    \begin{document}
    Hello, world!
    \end{document}
  '';

  # The notebook the notebook fixture builds (tests/notebookFixture.nix).
  fixtureNotebook = ./fixtures/notebook/fixture.md;

  # Evaluate a bespoke flake-parts configuration against the resolved inputs.
  # `self.inputs` must hold resolved flake objects: the raw `self` from
  # `import ./flake.nix` carries URL-string inputs, which crash flake-parts when
  # it computes `inputs'`.
  mkFixture = moduleConfig:
    inputs.flake-parts.lib.mkFlake {
      self = harnessFlake // {inputs = resolvedInputs;};
      inputs = resolvedInputs;
    }
    moduleConfig;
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
}
