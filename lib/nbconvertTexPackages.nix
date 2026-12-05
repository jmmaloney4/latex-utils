/*
The nbconvert slice: TeX Live packages (and the engine) that nbconvert's LaTeX
template and PDF exporter need beyond `scheme-basic` and the latex-utils base
set (`baseTexPackages.nix`). Returns an attrset name -> derivation, the same
shape as normalized `extraTexPackages`.

Provenance: moved from garden's nix/texlive-union.nix ("slice 3", garden#2398),
which derived it from the \usepackage lines of nbconvert's
templates/latex/{base,style_*}.tex.j2. Re-check it when nbconvert is bumped:
a missing entry fails the notebook build check (checks.notebook-fixture) with a
LaTeX missing-.sty error or "xelatex not found on PATH".
*/
{pkgs}: let
  names = [
    # Moved from garden's slice 3 unchanged.
    "adjustbox"
    "eurosym"
    "float" # not in scheme-basic (collection-latexrecommended)
    "fontspec"
    "grffile"
    "lm-math" # default OpenType math font for unicode-math under xelatex
    "pdfcol" # tcolorbox's breakable library \pdfcolInitStack
    "tcolorbox"
    "titling"
    "ucs" # utf8x input encoding option + alphabeta.sty ride here
    "ulem"
    "xetex" # the xelatex binary nbconvert's PDF exporter runs by name

    # Garden got these from its other slices (pandoc's template packages and
    # the documents' extraTexPackages). latex-utils has no such slices, so
    # each is listed here. Found by running `kpsewhich <name>.sty` for every
    # \usepackage in nbconvert 7.17.1's templates/latex/*.j2 against
    # scheme-basic + base set + the list above; these were the ones not found.
    "booktabs" # base.tex.j2: \usepackage{booktabs}
    "caption" # base.tex.j2: \usepackage{caption}
    "enumitem" # base.tex.j2: \usepackage[inline]{enumitem}
    "fancyvrb" # base.tex.j2: \usepackage{fancyvrb}
    "jknapltx" # provides mathrsfs.sty: \usepackage{mathrsfs}
    "parskip" # style_jupyter.tex.j2: \usepackage{parskip}
    "rsfs" # mathrsfs's font: "Font U/rsfs/m/n/12=rsfs10 not loadable" at \maketitle
    "soul" # base.tex.j2: \usepackage{soul}
    "unicode-math" # base.tex.j2 (xelatex branch): \usepackage{unicode-math}
    "upquote" # base.tex.j2: \usepackage{upquote}
  ];
in
  pkgs.lib.genAttrs names (name: pkgs.texlive.${name})
