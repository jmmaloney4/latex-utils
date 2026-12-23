{
  pkgs,
  lib,
  ...
}:
/*
Function: mkLatexPdfDocument

Description:
  Builds a LaTeX document into a PDF using `latexmk` with `lualatex`.
  It automatically discovers TeX Live packages from source files (`\usepackage` and
  `% CTAN:` comments) and combines them with explicitly provided `extraTexPackages`.
  It also handles font caching for `lualatex`.

Parameters (passed as an attribute set):
  name (string, required): The base name for the output PDF (e.g., "my-document").
                           If it doesn't end with ".pdf", ".pdf" will be appended.
  src (path, required): The source directory containing the LaTeX files.
  workingDirectory (string, optional, default: "."):
    The subdirectory within `src` where `latexmk` will be executed.
  inputFile (string, optional, default: "main.tex"):
    The main TeX file (relative to `workingDirectory`) to be compiled.
  outputPath (string, optional, default: "output.pdf"):
    The expected name of the PDF file produced by `latexmk` (relative to `workingDirectory`).
    This file will be moved to `$out`.
  extraTexPackages (attrset, list, or function, optional, default: []):
    Additional TeX Live packages to include. Can be:
    - A list of package name strings (e.g., ["amsmath" "xcolor"])
    - A list of TeX Live package derivations (e.g., [pkgs.texlive.amsmath])
    - A list of TeX Live package *objects* (e.g. [pkgs.texlive.amsfonts])
    - A function that takes discovered packages (attrset) and returns one of the above lists.
    - An attrset of already normalized packages (internal use).
    See `normalizeExtraTexPackages.nix` for full details on supported formats.
  _additionalTexInputs (list of paths or derivations, optional):
    Internally used by the module to add shared source roots (searched
    recursively) to TEXINPUTS, BIBINPUTS and BSTINPUTS, in precedence order.
    Exposed on the result as `passthru.additionalTexInputs`.
  _preNormalizedExtraPackages (attrset, optional):
    Internally used by the main module to pass already normalized `extraTexPackages`.
    If provided, `extraTexPackages` is ignored for normalization and source
    scanning is switched off, so this must already hold every package the
    document needs beyond `scheme`, including the ones its sources load
    (ADR 016).
  texPackages (attrset of derivations, optional, default: {}):
    An additional attribute set of TeX Live packages to include, typically for packages
    not found by name in `pkgs.texlive`.
  scheme (derivation, optional, default: pkgs.texlive.scheme-basic):
    The base TeX Live scheme to use.
  silent (boolean, optional, default: false):
    (Currently unused, placeholder for future quieter build options).
  stdenv (derivation, optional, default: pkgs.stdenvNoCC):
    The stdenv to use for building the document.
  nativeBuildInputs (list, optional, default: []):
    Additional native build inputs for the derivation.
  phases (list of strings, optional, default: ["unpackPhase" "buildPhase" "installPhase"]):
    Custom phases for the derivation.
  buildPhase (string, optional):
    Custom build phase script. Overrides the default `latexmk` call.
  installPhase (string, optional):
    Custom install phase script. Overrides the default install step, which
    rewrites the PDF trailer /ID to a content-derived value via qpdf (so builds are
    bit-reproducible) and moves the result to `$out`. A custom installPhase
    must do the same itself if it needs reproducible output.
  engine (string, optional, default: "lualatex"):
    Default engine passed to latexmk (one of: "lualatex", "xelatex", "pdflatex").

Returns:
  derivation: A Nix derivation that builds the LaTeX document into a PDF file.
              The output PDF will be available as `$out`.

Example:
  (callPackage ./mkLatexPdfDocument.nix {}) {
    name = "my-paper";
    src = ./src/my-paper-source;
    inputFile = "paper.tex";
    extraTexPackages = [ "biblatex-ieee" pkgs.texlive.pgfplots ];
  }
*/
args @ {
  name,
  src,
  workingDirectory ? ".",
  inputFile ? "main.tex",
  outputPath ? "output.pdf",
  texPackages ? {},
  scheme ? pkgs.texlive.scheme-basic,
  silent ? false,
  engine ? "lualatex",
  ...
}:
with lib;
let
  fixedName =
    if pkgs.lib.strings.hasSuffix ".pdf" name
    then name
    else "${name}.pdf";
  chosenStdenv = args.stdenv or pkgs.stdenvNoCC;

  # Import helpers
  findLatexFiles = import ../lib/findLatexFiles.nix {inherit pkgs lib;};
  findLatexPackages = import ../lib/findLatexPackages.nix {inherit pkgs lib;};
  normalizeHelpers = import ../lib/normalizeExtraTexPackages.nix {inherit pkgs lib;};
  finalizePdf = import ../lib/finalizePdf.nix {inherit pkgs;};
  baseTexPackages = import ../lib/baseTexPackages.nix {inherit pkgs;};

  # scan sources for \usepackage{…}
  # Skip scanning when pre-normalized packages are provided (e.g., by the module
  # system via document-processing.nix). The caller has already scanned and merged
  # discovered packages into _preNormalizedExtraPackages, so scanning here would be
  # redundant and would force src realization, breaking Linux CI sandbox.
  discovered =
    if args ? _preNormalizedExtraPackages
    then {}
    else let
      searchPaths = findLatexFiles {basePath = "${src}/${workingDirectory}";};
    in
      builtins.foldl' (a: b: a // b)
      {}
      (map (
        p:
          if (builtins.pathExists p)
          then findLatexPackages {fileContents = builtins.readFile p;}
          else {}
      ) (pkgs.lib.lists.unique searchPaths));

  # Handle extraTexPackages - check for pre-normalized packages first
  extraTexPackagesAttrs =
    # Check if we have pre-normalized packages from the module
    if args ? _preNormalizedExtraPackages
    then args._preNormalizedExtraPackages
    # Otherwise, check if it's already a non-empty attrset of derivations (pre-normalized)
    else if
      builtins.isAttrs (args.extraTexPackages or {})
      && (args.extraTexPackages or {}) != {}
      && builtins.all (name: lib.isDerivation (args.extraTexPackages.${name})) (builtins.attrNames (args.extraTexPackages or {}))
    then
      # Already normalized, use as is
      args.extraTexPackages or {}
    else
      # Original format (list of strings/derivations or function) - normalize it
      lib.addErrorContext "while normalizing extraTexPackages for document '${args.name}' (src: ${toString args.src})"
      (normalizeHelpers.normalizeExtraTexPackages {
        extraTexPackages = args.extraTexPackages or [];
        discoveredPackages = discovered;
      });

  # Shared source roots (the module's additionalSources and
  # commonAdditionalSources), in kpathsea precedence order. Each root has to
  # reach the build as a store path that carries string context. Without
  # context the derivation does not depend on that path, and a sandboxed
  # build cannot see it. Interpolating a Nix path copies it into the store with
  # context. A string root must already carry context (a derivation or a store
  # path). A plain string such as "/home/me/templates" is refused here, because
  # it would type-check and then fail inside the sandbox.
  additionalTexInputs =
    map (root: let
      rendered = "${root}";
    in
      if !(builtins.hasContext rendered)
      then throw "latex-utils: additional source '${rendered}' is not a Nix path or store path, so a sandboxed build cannot see it; pass a path (e.g. ./templates) or a derivation"
      else if lib.hasInfix ":" rendered || lib.hasInfix ";" rendered
      then throw "latex-utils: additional source '${rendered}' contains a kpathsea path separator (':' or ';')"
      else rendered)
    (args._additionalTexInputs or []);
  # `dir//` makes kpathsea search dir and every directory below it, so a class,
  # style or bibliography nested anywhere under a root resolves without
  # enumerating directories at evaluation time.
  texInputsValue = lib.concatStringsSep ":" (["."] ++ map (root: "${root}//") additionalTexInputs);

  allPackages =
    {
      inherit scheme;
    }
    // baseTexPackages
    // discovered
    // texPackages
    // extraTexPackagesAttrs;

  # texlive.combine is deprecated and will be removed in Nixpkgs 27.05
  # (see https://nixos.org/manual/nixpkgs/stable/#sec-language-texlive-user-guide).
  # Merge the package attrsets with // before flattening to a list so that the
  # rightmost source wins for overlapping keys (matching the pre-migration
  # combine semantics), instead of including both and producing conflicts.
  texEnv = pkgs.texlive.withPackages (_: builtins.attrValues allPackages);

  getExe = pkgs.lib.getExe;
  getExe' = pkgs.lib.getExe';

  # Prebuild fontconfig cache
  mkFontconfigCache = import ../lib/mkFontconfigCache.nix;
  fontconfigCache = mkFontconfigCache {
    inherit pkgs;
    fonts = [texEnv];
  };
in
  chosenStdenv.mkDerivation {
    inherit src;
    name = fixedName;

    passthru = {inherit additionalTexInputs;};

    nativeBuildInputs =
      (args.nativeBuildInputs or [])
      ++ finalizePdf.nativeBuildInputs
      ++ [
        texEnv
        pkgs.fontconfig
        fontconfigCache
      ];

    phases = args.phases or ["unpackPhase" "buildPhase" "installPhase"];

    buildPhase =
      args.buildPhase
      or ''
        ls -al
        echo $(pwd)

        export HOME=$(pwd)
        export XDG_CACHE_HOME="$HOME/.cache"
        export TEXMFVAR="$XDG_CACHE_HOME/texmf-var"
        export TEXMFCACHE="$XDG_CACHE_HOME/texmf-var"
        export TEXMFCONFIG="$XDG_CACHE_HOME/texmf-config"
        export TEXMFHOME="$XDG_CACHE_HOME/texmf-home"
        # The shared roots go on every kpathsea search path a document build
        # resolves through: TEXINPUTS for .tex/.cls/.sty, BIBINPUTS for .bib
        # databases (bibtex, and biber via kpsewhich), BSTINPUTS for .bst
        # styles. The trailing ":" keeps the TeX Live defaults.
        for kpseVar in TEXINPUTS BIBINPUTS BSTINPUTS; do
          if [ -n "''${!kpseVar:-}" ]; then
            export "$kpseVar=${texInputsValue}:''${!kpseVar}"
          else
            export "$kpseVar=${texInputsValue}:"
          fi
        done
        export FONTCONFIG_CACHE_DIR="${fontconfigCache}/fontconfig"
        export FONTCONFIG_FILE="${pkgs.fontconfig.out}/etc/fonts/fonts.conf"

        mkdir -p "$TEXMFCACHE" "$TEXMFVAR" "$TEXMFCONFIG" "$TEXMFHOME" "$FONTCONFIG_CACHE_DIR"
        mkdir -p "$HOME/.texlive2024/texmf-var"

        echo "==== ENVIRONMENT ===="
        env | grep TEXMF || true
        env | grep XDG_ || true
        env | grep FONT || true
        echo "==== Directory listings ===="
        ls -al "$TEXMFVAR" || true
        ls -al "$TEXMFCACHE" || true
        ls -al "$HOME/.texlive2024/texmf-var" || true
        ls -al "$FONTCONFIG_CACHE_DIR" || true

        cd ${workingDirectory}

        ${getExe' texEnv "luaotfload-tool"} --update --force

        ${getExe' texEnv "latexmk"} \
          -f -interaction=nonstopmode \
          -pdf -${engine} -bibtex \
          -jobname=output \
          ${inputFile}
      '';

    installPhase =
      args.installPhase
      or (finalizePdf.script {input = "output.pdf";});
  }
