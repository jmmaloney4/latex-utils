# `lib` is always nixpkgs' lib, taken from `pkgs`: lib/default.nix passes its
# own latex-utils attrset under that name, which has no hasSuffix,
# escapeShellArg, etc. Ignoring the caller's `lib` makes the flake-less export
# and the module path evaluate identically.
{pkgs, ...}: let
  inherit (pkgs) lib;
in
  /*
  Function: mkMystPdfDocument

  Description:
    Builds an executed MyST notebook into a PDF. The notebook's `{code-cell}`
    fences are run at build time (`jupytext --execute`), so figures and computed
    numbers come from the code. Then `jupyter nbconvert --to pdf` renders it with
    the `xelatex` engine and latex-utils' thin nbconvert template, which adds
    what nbconvert's own template is missing for pandoc's output (see
    `nbconvert-template/latex-utils/index.tex.j2`).

    The build runs in its own TeX Live env: scheme-basic + the latex-utils base
    set + the nbconvert slice (`nbconvertTexPackages.nix`) + extraTexPackages.
    Like every document package, `$out` is the PDF file itself with a
    deterministic trailer /ID (`finalizePdf.nix`). The engine is always xelatex
    (nbconvert's default `latex_command`) and is independent of
    `latex-utils.latexmk.engine`.

  Parameters (passed as an attribute set):
    name (string, required): Name of the derivation; ".pdf" is appended if absent.
    src (path, required): A single MyST notebook, a `.md` file in Jupytext's
                          `md:myst` format with a `kernelspec` in its front matter.
    pythonPackages (function, optional, default: ps: [ps.numpy ps.scipy ps.matplotlib ps.pandas]):
      Libraries the notebook imports, picked from `pkgs.python3Packages`.
      jupytext, nbconvert, ipykernel and matplotlib-inline are always added.
    hideInputTags (list of strings, optional, default: ["hide-input"]):
      Cell tags whose source is dropped from the PDF while their output is kept.
    extraTexPackages (list or function, optional, default: []):
      Same formats as for `mkLatexPdfDocument`; normalized here with no
      discovered packages.
    _preNormalizedExtraPackages (attrset, optional):
      Used by the module to pass already normalized (module-level merged with
      document-level) extra packages. If given, `extraTexPackages` is ignored.

  Returns:
    derivation: Builds the notebook into a PDF file at `$out`.

  Example:
    (import ./mkMystPdfDocument.nix {inherit pkgs lib;}) {
      name = "homework";
      src = ./homework.md;
      pythonPackages = ps: [ps.numpy ps.sympy];
    }
  */
  args @ {
    name,
    src,
    pythonPackages ? (ps: [ps.numpy ps.scipy ps.matplotlib ps.pandas]),
    hideInputTags ? ["hide-input"],
    ...
  }: let
    fixedName =
      if lib.hasSuffix ".pdf" name
      then name
      else "${name}.pdf";

    normalizeHelpers = import ./normalizeExtraTexPackages.nix {inherit pkgs lib;};
    finalizePdf = import ./finalizePdf.nix {inherit pkgs;};
    baseTexPackages = import ./baseTexPackages.nix {inherit pkgs;};
    nbconvertTexPackages = import ./nbconvertTexPackages.nix {inherit pkgs;};

    extraTexPackagesAttrs =
      if args ? _preNormalizedExtraPackages
      then args._preNormalizedExtraPackages
      else
        lib.addErrorContext "while normalizing extraTexPackages for notebook '${name}'"
        (normalizeHelpers.normalizeExtraTexPackages {
          extraTexPackages = args.extraTexPackages or [];
          discoveredPackages = {};
        });

    # Rightmost wins for overlapping keys, so a consumer's extra can override the
    # base set or the slice (same precedence as mkLatexPdfDocument).
    allPackages =
      {scheme = pkgs.texlive.scheme-basic;}
      // baseTexPackages
      // nbconvertTexPackages
      // extraTexPackagesAttrs;

    texEnv = pkgs.texlive.withPackages (_: builtins.attrValues allPackages);

    python = pkgs.python3.withPackages (ps:
      [ps.jupytext ps.nbconvert ps.ipykernel ps.matplotlib-inline]
      ++ pythonPackages ps);

    templateDir = ./nbconvert-template;
  in
    (args.stdenv or pkgs.stdenvNoCC).mkDerivation {
      name = fixedName;

      nativeBuildInputs =
        finalizePdf.nativeBuildInputs
        ++ [python texEnv pkgs.pandoc];

      # The notebook is the whole source; there is nothing to unpack. $out is a
      # single PDF file, so there is nothing for fixupPhase to patch either.
      dontUnpack = true;
      dontFixup = true;

      # matplotlib-inline renders figures without a display.
      MPLBACKEND = "module://matplotlib_inline.backend_inline";

      buildPhase = ''
        export HOME=$TMPDIR
        python -m ipykernel install --user --name python3
        cp ${src} notebook.md
        jupytext --from md:myst --to ipynb --execute notebook.md
        jupyter-nbconvert notebook.ipynb --to pdf --output notebook \
          --TemplateExporter.extra_template_basedirs=${templateDir} \
          --template latex-utils \
          --TagRemovePreprocessor.enabled=True \
          --TagRemovePreprocessor.remove_input_tags=${lib.escapeShellArg (builtins.toJSON hideInputTags)}
      '';

      installPhase = finalizePdf.script {input = "notebook.pdf";};
    }
