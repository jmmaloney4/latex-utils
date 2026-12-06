{lib}: rec {
  # Define custom types for extraTexPackages
  extraTexPackagesType =
    lib.types.either
    (lib.types.either
      (lib.types.listOf lib.types.str)
      (lib.types.listOf lib.types.package))
    (lib.types.functionTo (lib.types.listOf lib.types.package));

  additionalSourcePathType = lib.types.addCheck lib.types.path (
    path:
      !(lib.hasInfix ":" (toString path) || lib.hasInfix ";" (toString path))
  );
  additionalSourcesType = lib.types.listOf additionalSourcePathType;

  # LaTeX document type definition
  docType = lib.types.submodule {
    options = {
      name = lib.mkOption {
        type = lib.types.str;
        description = "Name of the output PDF/package";
        example = "my-paper.pdf";
      };

      src = lib.mkOption {
        type = lib.types.path;
        description = "Source directory for the LaTeX document";
        example = ./my-paper;
      };

      inputFile = lib.mkOption {
        type = lib.types.str;
        default = "main.tex";
        description = "Main .tex file (relative to src)";
        example = "main.tex";
      };

      workingDirectory = lib.mkOption {
        type = lib.types.str;
        default = ".";
        description = "Working directory within src for the LaTeX document";
        example = ".";
      };

      additionalSources = lib.mkOption {
        type = additionalSourcesType;
        default = [];
        description = ''
          Additional source directories to make available from this document's
          working directory during per-system document processing.

          Useful for shared templates, document classes, bibliographies, and
          other common LaTeX assets without duplicating them into each document
          source directory.
        '';
        example = lib.literalExpression ''
          [
            ./templates
            ./shared-bibliography
          ]
        '';
      };

      extraTexPackages = lib.mkOption {
        type =
          lib.types.either
          (lib.types.either
            (lib.types.listOf lib.types.str)
            (lib.types.listOf lib.types.package))
          (lib.types.functionTo (lib.types.listOf lib.types.package));
        default = [];
        description = ''
          Extra TeX Live packages to include for this document.
          Can be:
          - List of package names (strings): ["'mathrsfs'" "'xcolor'"]
          - List of derivations: [pkgs.texlive.mathrsfs pkgs.myCustomTexPackage]
          - A function that takes `pkgs.texlive` and returns a list of derivations: `texlive: [ texlive.mathrsfs texlive.xcolor ]`

          Note: Lists must be homogeneous (all strings OR all derivations).
          Functions must return lists of derivations.

          See: https://nixos.wiki/wiki/TexLive#Customizing_TeX_Live_environments
        '';
        example = lib.literalExpression ''
          # List of package name strings
          ["'mathrsfs'" "'xcolor'"]

          # List of derivations
          [pkgs.texlive.mathrsfs pkgs.myCustomTexPackage]

          # Function (for dynamic package selection)
          (discovered: if builtins.hasAttr "tikz" discovered
                       then [pkgs.texlive.pgfplots]
                       else [])
        '';
      };
    };
  };

  # Notebook (executed MyST) document type definition. A separate submodule from
  # docType on purpose: a notebook cannot carry `inputFile` or
  # `workingDirectory`, and a LaTeX document cannot carry `pythonPackages`.
  notebookType = lib.types.submodule {
    options = {
      name = lib.mkOption {
        type = lib.types.str;
        description = ''
          Name of the output PDF/package. `.pdf` is optional; the package
          attribute is the name without `.pdf`, as for LaTeX documents.
        '';
        example = "homework-solutions.pdf";
      };

      src = lib.mkOption {
        type = lib.types.path;
        description = ''
          A single MyST notebook: a `.md` file in Jupytext's `md:myst` format
          (YAML front matter naming a kernel, code in `{code-cell}` fences).
          A path that does not end in `.md` is refused at evaluation time.
        '';
        example = lib.literalExpression "./homework-solutions.md";
      };

      pythonPackages = lib.mkOption {
        type = lib.types.functionTo (lib.types.listOf lib.types.package);
        default = ps: [ps.numpy ps.scipy ps.matplotlib ps.pandas];
        defaultText = lib.literalExpression "ps: [ps.numpy ps.scipy ps.matplotlib ps.pandas]";
        description = ''
          Libraries the notebook imports, picked from `pkgs.python3Packages`.
          jupytext, nbconvert, ipykernel and matplotlib-inline are always added.
        '';
        example = lib.literalExpression "ps: [ps.numpy ps.sympy]";
      };

      hideInputTags = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = ["hide-input"];
        description = "Cell tags whose source is dropped from the PDF while their output is kept.";
      };

      extraTexPackages = lib.mkOption {
        # Same type as the module-level option (Decision 1: same type and
        # normalization as for LaTeX documents).
        type = extraTexPackagesType;
        default = [];
        description = ''
          Extra TeX Live packages for this notebook, on top of the nbconvert
          slice. Same formats as `documents.*.extraTexPackages`, and merged with
          module-level `latex-utils.extraTexPackages` the same way (the
          notebook's own entries win).
        '';
        example = lib.literalExpression ''["mathtools"]'';
      };
    };
  };
}
