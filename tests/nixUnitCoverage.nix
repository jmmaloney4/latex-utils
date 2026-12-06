{
  pkgs,
  nixUnitLib,
  ...
}: let
  latexLib = import ../lib/default.nix {inherit pkgs;};
in
  nixUnitLib.coverage.addCoverage latexLib {
    trace = {
      testExposed = {
        expr = builtins.isFunction latexLib.trace;
        expected = true;
      };
    };

    findLatexFiles = {
      testExposed = {
        expr = builtins.isFunction latexLib.findLatexFiles;
        expected = true;
      };
    };

    findLatexPackages = {
      testExposed = {
        expr = builtins.isFunction latexLib.findLatexPackages;
        expected = true;
      };
    };

    mkLatexPdfDocument = {
      testExposed = {
        expr = builtins.isFunction latexLib.mkLatexPdfDocument;
        expected = true;
      };
    };

    mkMystPdfDocument = {
      testExposed = {
        expr = builtins.isFunction latexLib.mkMystPdfDocument;
        expected = true;
      };
    };

    mkLatexDocument = {
      testExposed = {
        expr = builtins.isFunction latexLib.mkLatexDocument;
        expected = true;
      };
    };
  }
