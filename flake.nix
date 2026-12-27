{
  description = "Easily compile latex documents with nix flakes.";

  inputs = {
    nixpkgs.follows = "jackpkgs/nixpkgs";

    jackpkgs = {
      url = "github:jmmaloney4/jackpkgs";
    };
    flake-parts.follows = "jackpkgs/flake-parts";
    systems.follows = "jackpkgs/systems";
    nix-unit.follows = "jackpkgs/nix-unit";
    flake-root.follows = "jackpkgs/flake-root";
    mission-control.url = "github:Platonic-Systems/mission-control";
    mkdocs-flake = {
      url = "github:applicative-systems/mkdocs-flake";
      # Follow the fleet nixpkgs pin (#83) so mkdocs-flake does not drag a
      # second, stale nixpkgs into the lock. (mkdocs-flake no longer has a
      # treefmt-nix input, so there is nothing else to follow; #98.)
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = flakeInputs @ {
    flake-parts,
    nix-unit,
    jackpkgs,
    systems,
    ...
  }:
    flake-parts.lib.mkFlake {inputs = flakeInputs;} {
      systems = import systems;
      imports = [
        flakeInputs.nix-unit.modules.flake.default
        flakeInputs.mission-control.flakeModule
        flakeInputs.flake-parts.flakeModules.modules
        flakeInputs.mkdocs-flake.flakeModule

        # jackpkgs modules (all -- unused modules like python/nodejs/pulumi are
        # no-ops unless explicitly enabled)
        jackpkgs.flakeModules.default

        # Note: ./modules/latex-utils.nix is auto-discovered by flake-parts.modules
        # and published as outputs.modules.flake.latex-utils
      ];
      jackpkgs = {
        checks = {
          # No JS/TS test suite in this project — only a Pulumi deploy script.
          vitest.enable = false;
        };

        # Per-project gcloud profile isolation (ADR 027). This repo deploys to
        # GCP via Pulumi (GCS state + KMS under jmmaloney4-admin), so pin its
        # gcloud state to ~/.config/gcloud-profiles/jmmaloney4 via CLOUDSDK_CONFIG
        # to prevent ADC/account cross-talk when switching between repos. No
        # iamOrg is set here, so the profile must be specified explicitly.
        gcp.profile = "jmmaloney4";

        nodejs = {
          enable = true;
          # The default (inputs.self.outPath) is a string, which jackpkgs'
          # lib.fileset-based pnpm source narrowing rejects. Pass a real path.
          projectRoot = ./.;
          pnpmDepsHash = "sha256-vuOUNclFYpORBZpK1/06Ma0SdkCHbXQTbQ6ezRqt5KU=";
        };

        pulumi = {
          enable = true;
          backendUrl = "gs://jmmaloney4-pulumi-state";
          secretsProvider = "gcpkms://projects/jmmaloney4-admin/locations/us-east5/keyRings/pulumi-secrets-ring/cryptoKeys/pulumi-secrets-key";
          stacks = [
            {
              path = "deploy/www/docs";
              stacks = ["dev" "prod"];
            }
          ];
        };
      };
      perSystem = {
        config,
        pkgs,
        lib,
        system,
        inputs',
        self',
        ...
      }: let
        # Shared flake-parts fixtures for the integration tests: built once
        # here and handed to every test that needs a flake, so the module
        # graph is evaluated once per fixture, not once per test file
        # (jmmaloney4/latex-utils#36). Pure/unit tests do not take it.
        fixtures = import ./tests/fixtures.nix {
          inherit pkgs system;
          inputs = flakeInputs;
        };
        # A document called through the library with an `outputPath` that names
        # another file than the one latexmk writes, because the build pins the
        # job name. The module has no such option, so this goes to the builder
        # directly. checks.build-in-place builds it in place and compares the
        # result with its store build.
        namedOutput = import ./lib/mkLatexPdfDocument.nix {inherit pkgs lib;} {
          name = "test.pdf";
          src = fixtures.withDocument.packages.${system}.test.src;
          outputPath = "named.pdf";
        };
      in {
        flake-root = {
          projectRootFile = "flake.nix";
        };
        documentation.mkdocs-root = ./.;
        nix-unit = {
          # Every flake input, and every input of an input as "parent/child", so
          # the sandboxed nix-unit run overrides the whole lock graph and fetches
          # nothing (#4). Derived from flakeInputs, so a lock bump needs no edit
          # here: a hand-written list missed transitive ones such as
          # jackpkgs/lean4-nix/flake-parts/nixpkgs-lib. Non-flake inputs are
          # skipped: they cannot be passed as flake overrides.
          inputs = let
            closure = prefix: ins:
              lib.concatMapAttrs (name: input:
                {"${prefix}${name}" = input;}
                // closure "${prefix}${name}/" input.inputs)
              # Only flakes can be overridden as flakes; a `file` or `flake = false`
              # input (e.g. determinate-nixd binaries) is not a directory flake.
              (lib.filterAttrs (_: input: (input._type or null) == "flake") ins);
          in
            closure "" (removeAttrs flakeInputs ["self"])
            // {latex-utils = flakeInputs.self;};
          tests =
            {
              findLatexPackages = import ./tests/findLatexPackages.nix {
                inherit pkgs lib;
                findLatexPackages = import ./lib/findLatexPackages.nix {inherit pkgs lib;};
              };
              nixUnitCoverage = import ./tests/nixUnitCoverage.nix {
                inherit pkgs;
                nixUnitLib = flakeInputs.nix-unit.lib;
              };
              extraTexPackages = import ./tests/extraTexPackages.nix {
                inherit pkgs lib;
              };
              unifiedTexLive = import ./tests/unifiedTexLive.nix {
                inherit pkgs lib;
              };
              documentLevelPackages = import ./tests/documentLevelPackages.nix {
                inherit pkgs lib;
              };
              devShellLatexUtils = import ./tests/devShellLatexUtils.nix {
                inherit pkgs lib system fixtures;
              };
              normalizeExtraTexPackages = import ./tests/normalizeExtraTexPackages.nix {
                inherit pkgs lib;
              };
              devShellFragments = import ./tests/devShellFragments.nix {
                inherit pkgs lib system fixtures;
              };
              documentsPackage = import ./tests/documentsPackage.nix {
                inherit pkgs lib system;
                inputs = flakeInputs;
              };
              # Documentation validation tests
              documentationValidation = import ./tests/documentationValidation.nix {
                inherit pkgs lib system fixtures;
              };
              accessPathValidation = import ./tests/accessPathValidation.nix {
                inherit pkgs lib system fixtures;
              };
              packageReferenceValidation = import ./tests/packageReferenceValidation.nix {
                inherit pkgs lib system fixtures;
              };
              documentationIntegrationCheck = import ./tests/documentationIntegrationCheck.nix {
                inherit pkgs lib system fixtures;
              };
              latexmkEngineAndOutputs = import ./tests/latexmkEngineAndOutputs.nix {
                inherit pkgs lib system;
                inputs = flakeInputs;
              };
              composableSources = import ./tests/composableSources.nix {
                inherit pkgs lib;
              };
              notebooks = import ./tests/notebooks.nix {
                inherit pkgs lib system fixtures;
              };
              discoveredPackagesReachDocuments = import ./tests/discoveredPackagesReachDocuments.nix {
                inherit pkgs lib;
              };
              unavailableSources = import ./tests/unavailableSources.nix {
                inherit pkgs lib system fixtures;
              };
            }
            // (import ./tests/testModuleLevel.nix {inherit pkgs lib;})
            // (import ./tests/moduleOptions.nix {inherit pkgs lib;})
            // (import ./tests/vscodeSettingsContent.nix {inherit pkgs lib;})
            // (import ./tests/normalizeErrorPaths.nix {inherit pkgs lib;});
        };
        checks.composable-sources-e2e = import ./tests/composableSourcesE2e.nix {
          inherit pkgs lib;
        };
        checks.deterministic-pdf-id = import ./tests/deterministicPdfId.nix {
          inherit pkgs lib;
        };
        # Builds a real notebook through the module (ADR 015); this is the guard
        # for nbconvert-slice and template drift.
        checks.notebook-fixture = import ./tests/notebookFixture.nix {
          inherit pkgs lib;
          fromModule = fixtures.withNotebook.packages.${system}.notebook-fixture;
        };
        # Builds a document through the module that declares no TeX packages and
        # loads one from its source; this is the guard for discovered packages
        # reaching per-document builds (ADR 016).
        checks.discovered-packages-e2e = import ./tests/discoveredPackagesE2e.nix {
          inherit pkgs;
          pdf = fixtures.withDiscoveredOnly.packages.${system}.discovered-only;
        };
        # A file a Nix build cannot see (git-annex and git-lfs content): the
        # helpers on written logs, the flake check on the engine's own error
        # lines, and the in-place build against a repository made in the test
        # (ADR 017).
        checks.unavailable-sources = import ./tests/unavailableSourcesCheck.nix {
          inherit pkgs;
        };
        checks.annexed-figure = import ./tests/annexedFigureE2e.nix {
          inherit pkgs;
          report = fixtures.withAnnexedFigure.checks.${system}.latex;
        };
        checks."lfs-pointer" = import ./tests/lfsPointerE2e.nix {
          inherit pkgs;
          report = fixtures.withLfsPointer.checks.${system}.latex;
        };
        checks.flake-check = import ./tests/flakeCheckE2e.nix {
          inherit pkgs;
          report = fixtures.withFlakeCheck.checks.${system}.latex;
        };
        # What "record" mode refuses: a document that reads a file a Nix build
        # cannot see and has an error of its own. The "record" build of the
        # broken-bibliography fixture must fail (ADR 017).
        checks."blocked-with-other-errors" = import ./tests/blockedWithOtherErrorsE2e.nix {
          inherit pkgs;
          check = let
            p = import ./modules/latex-utils/document-processing.nix {
              inherit pkgs lib;
              documents = [
                {
                  name = "annexed-broken-bib.pdf";
                  src = ./tests/fixtures/annexed-broken-bib;
                }
              ];
              notebooks = [];
              moduleExtraTexPackages = [];
            };
          in
            (p.mkDoc (builtins.head p.processedDocuments)).check;
        };
        checks.build-in-place = import ./tests/buildInPlaceE2e.nix {
          inherit pkgs;
          program = fixtures.withAnnexedFigure.apps.${system}.annexed-figure.program;
          locatedProgram = fixtures.withAnnexedFigureLocated.apps.${system}.annexed-figure.program;
          rootProgram = fixtures.withAnnexedFigureAtRoot.apps.${system}.annexed-figure.program;
          # A document with no file a Nix build cannot see, built through the
          # library with an `outputPath` that names another file than the one
          # latexmk writes (the module has no such option). Its in-place output
          # is compared with its store build's.
          plainSource = namedOutput.src;
          plainProgram = "${namedOutput.buildInPlace}/bin/test";
          plainPdf = namedOutput;
        };
        # treefmt config is managed by jackpkgs.fmt module
        # alejandra and latexindent are enabled by default
        jackpkgs.fmt = {
          excludes = [
            "template/**"
            "deploy/**"
          ];
          mdformat.validate = false; # LaTeX markdown in docs
        };
        mission-control = {
          scripts = {
            fmt = {
              description = "Format all Nix files";
              exec = "${lib.getExe pkgs.alejandra} .";
              category = "Tools";
            };
          };
        };
        devShells = {
          default = pkgs.mkShell {
            inputsFrom = [
              config.mission-control.devShell
              config.jackpkgs.outputs.devShell
            ];
          };
        };
      };
      # For backward compatibility, as per ADR-007
      flake = {
        flakeModule = import ./modules/latex-utils.nix;
        modules.flake.latex-utils = ./modules/latex-utils.nix;
      };
    };
}
