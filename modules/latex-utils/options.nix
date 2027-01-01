{
  lib,
  flake-parts-lib,
  types,
}: {
  options = {
    # Module-Level Options (Not Per-System)
    # These are global configuration options that apply across all systems
    latex-utils = {
      documents = lib.mkOption {
        type = lib.types.listOf types.docType;
        default = [];
        description = "List of LaTeX documents to build as packages";
      };

      notebooks = lib.mkOption {
        type = lib.types.listOf types.notebookType;
        default = [];
        description = ''
          List of executed MyST notebooks to build as packages. Each becomes a
          package whose output is a PDF file, like `documents`. The two lists
          share one package namespace: two entries (of either kind) that map to
          the same package name are refused at evaluation time. See
          docs/internal/decisions/015-executed-myst-notebooks-as-documents.md.
        '';
        example = lib.literalExpression ''
          [
            {
              name = "homework-solutions.pdf";
              src = ./homework-solutions.md;
            }
          ]
        '';
      };

      extraTexPackages = lib.mkOption {
        type = types.extraTexPackagesType;
        default = [];
        description = ''
          Extra TeX Live packages to include for ALL documents and environments.
          These packages are merged with document-specific packages.

          Can be:
          - List of package names (strings): ["mathrsfs" "xcolor"]
          - List of derivations: [pkgs.texlive.mathrsfs pkgs.myCustomTexPackage]
          - A function that takes `pkgs.texlive` and returns a list of derivations: `texlive: [ texlive.mathrsfs texlive.xcolor ]`

          Note: Lists must be homogeneous (all strings OR all derivations).
          Functions must return lists of derivations.
          Document-specific packages take precedence in case of conflicts.
        '';
        example = lib.literalExpression ''
          # Common packages for all documents
          ["amsmath" "amssymb" "mathtools" "unicode-math"]
        '';
      };

      commonAdditionalSources = lib.mkOption {
        type = types.additionalSourcesType;
        default = [];
        description = ''
          Additional source directories to make available from every document's
          working directory.

          Useful for repository-wide shared LaTeX resources such as document
          classes, style files, bibliographies, and assets that should be
          available to every configured document.
        '';
        example = lib.literalExpression ''
          [
            ./templates
            ./shared-bibliography
          ]
        '';
      };

      enableVSCode = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Whether to enable VS Code integration in devShells";
      };

      flakeFormatter = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Whether to provide a flake formatter for .tex files";
      };

      flakeCheck = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Whether to add a flake check, `checks.<system>.latex`, that builds
          every document and notebook.

          A LaTeX document that reads a file a Nix build cannot see does not
          fail the check: git-annex and git-lfs keep the content of a file
          outside the tracked tree, and the store copy of the source holds a
          link that points at nothing, or a pointer. The check's output,
          `report`, names the document and the files; any other error in it
          still fails the build. Build such a document with
          `nix run .#<package>`, which reads it from the working tree.
        '';
      };

      latexmk = {
        engine = lib.mkOption {
          type = lib.types.enum ["lualatex" "xelatex" "pdflatex"];
          default = "lualatex";
          description = "Default LaTeX engine for latexmk. Affects CLI builds, VS Code settings, and generated recipes.";
          example = "xelatex";
        };
      };
    };

    # Per-System Options (Using flake-parts transposition)
    # These define shell fragments that will be available as outputs.latex-utils.${system}.*
    perSystem = flake-parts-lib.mkPerSystemOption {
      options.latex-utils = {
        unifiedTexShell = lib.mkOption {
          type = lib.types.package;
          description = "Composable devshell fragment with unified TeX Live environment";
          readOnly = true;
        };

        vscodeShell = lib.mkOption {
          type = lib.types.package;
          description = "Composable devshell fragment with TeX environment + VSCode integration";
          readOnly = true;
        };
      };
    };
  };
}
