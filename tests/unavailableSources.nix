# A Nix build cannot see content that git keeps outside the tracked tree
# (ADR 017). These tests pin what evaluation decides: where the in-place build
# looks for a document's source, that the check builds the same document in
# "record" mode with the same TeX Live environment, and that a document cannot
# take the module's own app name. What the builder reports is decided after TeX
# has run, and is covered by the checks unavailable-sources, annexed-figure,
# lfs-pointer and build-in-place.
{
  pkgs,
  lib,
  system,
  fixtures,
}: let
  # Checked-in paths: package discovery reads them at evaluation time, and the
  # sandboxed nix-unit check cannot realise a derivation-backed source.
  documents = [
    {
      name = "annexed-figure.pdf";
      src = ./fixtures/annexed-figure;
    }
    {
      name = "lfs-pointer.pdf";
      src = ./fixtures/lfs-pointer;
    }
  ];

  # This directory stands in for the root of a flake that declares both
  # documents.
  processing = import ../modules/latex-utils/document-processing.nix {
    inherit pkgs lib documents;
    notebooks = [];
    moduleExtraTexPackages = [];
    flakeRoot = toString ./.;
  };
  # The same with no flake root known, as for a fixture whose `self` has no
  # source path.
  processingWithoutRoot = import ../modules/latex-utils/document-processing.nix {
    inherit pkgs lib documents;
    notebooks = [];
    moduleExtraTexPackages = [];
  };

  byName = processing: name:
    builtins.head (lib.filter (p: p.doc.name == name) processing.processedDocuments);

  annexed = processing.mkDoc (byName processing "annexed-figure.pdf");
  lfs = processing.mkDoc (byName processing "lfs-pointer.pdf");
  annexedWithoutRoot = processingWithoutRoot.mkDoc (byName processingWithoutRoot "annexed-figure.pdf");

  # The TeX Live environment is the third build input, after the caller's and
  # the PDF tools.
  texEnv = drv: builtins.elemAt drv.nativeBuildInputs 2;

  apps = fixtures.withAnnexedFigure.apps.${system};

  # The same document in a flake whose `self` has a source path, which is what
  # a real flake passes to the module.
  located = fixtures.withAnnexedFigureLocated;

  # The program starts with `location="…"`, the path it looks in below the top
  # of the checkout, or `location=""` when it takes the source directory as its
  # argument. In double quotes, because a document's directory may have a
  # space in its name. What the program then does with it is run by the check
  # build-in-place.
  locationLine = drv:
    lib.findFirst (line: lib.hasPrefix "location=" line) "" (lib.splitString "\n" drv.buildInPlace.text);
  embeddedLocation = drv:
    lib.removePrefix "location=\"" (lib.removeSuffix "\"" (locationLine drv));
in {
  testSourceIsLocatedInsideTheFlake = {
    expr = annexed.build.passthru.sourceLocation;
    expected = "fixtures/annexed-figure";
  };

  testSourceOutsideTheFlakeHasNoLocation = {
    expr = processing.sourceLocation {src = pkgs.hello;};
    expected = null;
  };

  testTheLocationIsQuotedInTheProgram = {
    expr = map locationLine [annexed.build annexedWithoutRoot.build];
    expected = [''location="fixtures/annexed-figure"'' ''location=""''];
  };

  testPackageBuildKeepsItsName = {
    expr = annexed.build.name;
    expected = "annexed-figure.pdf";
  };

  testCheckBuildIsMarkedAsSuch = {
    expr = annexed.check.name;
    expected = "check-annexed-figure.pdf";
  };

  testCheckAndPackageShareTheTeXEnvironment = {
    expr = texEnv annexed.build == texEnv annexed.check;
    expected = true;
  };

  testInPlaceBuildFindsTheSourceFromTheCheckout = {
    expr = embeddedLocation annexed.build;
    expected = "fixtures/annexed-figure";
  };

  testInPlaceBuildAsksForTheSourceWithoutAFlakeRoot = {
    expr = {
      location = embeddedLocation annexedWithoutRoot.build;
      asks = lib.hasInfix "Pass the source directory" annexedWithoutRoot.build.buildInPlace.text;
    };
    expected = {
      location = "";
      asks = true;
    };
  };

  # The module takes the root from the flake's own source path. Without this
  # the document-processing tests above would still pass, and every app would
  # ask for a source directory that it could have found.
  testModuleGivesTheInPlaceBuildTheFlakeRoot = {
    expr = embeddedLocation located.packages.${system}.annexed-figure;
    expected = "fixtures/annexed-figure";
  };

  testAFixtureWithoutASourcePathHasNoLocation = {
    expr = {
      location = embeddedLocation fixtures.withAnnexedFigure.packages.${system}.annexed-figure;
      recorded = fixtures.withAnnexedFigure.packages.${system}.annexed-figure.passthru.sourceLocation;
    };
    expected = {
      location = "";
      recorded = null;
    };
  };

  # A document whose source is the flake's own directory, `src = ./.`, as in
  # the template, is located at "." and its program says so. Without this the
  # location was null, and the template's document was reported as "not inside
  # the flake that builds it" (latex-utils#117 review).
  testADocumentAtTheFlakeRootIsLocatedThere = {
    expr = let
      doc = fixtures.withAnnexedFigureAtRoot.packages.${system}.annexed-figure;
    in {
      unit = processing.sourceLocation {src = ./.;};
      recorded = doc.passthru.sourceLocation;
      program = embeddedLocation doc;
      says = lib.hasInfix "The source directory defaults to the checkout itself." doc.buildInPlace.text;
    };
    expected = {
      unit = ".";
      recorded = ".";
      program = ".";
      says = true;
    };
  };

  # Both engine shapes classify the same way, so both get the same treatment
  # here: one check build each.
  testLfsDocumentAlsoGetsACheckBuild = {
    expr = lfs.check.name;
    expected = "check-lfs-pointer.pdf";
  };

  # The module's own app comes first, then one per LaTeX document.
  testEachDocumentHasAnApp = {
    expr = builtins.attrNames apps;
    expected = ["annexed-figure" "vscode-settings-custom"];
  };

  testAppRunsTheInPlaceBuild = {
    expr = lib.hasSuffix "/bin/annexed-figure" apps.annexed-figure.program;
    expected = true;
  };

  # As for a package name: a document named after the module's own app would be
  # shadowed, so it is refused when the app list is first forced.
  testReservedAppNameIsRefused = {
    expr = let
      forced = builtins.tryEval (builtins.attrNames fixtures.withReservedAppName.apps.${system});
    in {
      success = forced.success;
      value = false;
    };
    expected = {
      success = false;
      value = false;
    };
  };
}
