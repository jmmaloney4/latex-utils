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
    For a caller that passes its own `buildPhase`, which may read it. The default
    build pins latexmk's job name, so it always writes `output.pdf` whatever this
    says, and the default install phase finalizes that file.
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
  unavailableSources ("fail" or "record", optional, default "fail"):
    What the default build phases do when LaTeX reads a file of `src` whose
    content is not in the build's copy. A Nix build gets the tracked tree only,
    and two systems keep file content outside it: git-annex stores a file as a
    symlink into `.git`, which the copy keeps as a link pointing at nothing,
    and git-lfs stores a file whose content was not fetched as a pointer, a
    few lines of text.
    - "fail": the build fails, and its last lines name the files and the
      command that builds the document from the working tree instead
      (`passthru.buildInPlace`).
    - "record": latexmk is run once more with a stand-in (`lib/stand-ins`)
      in place of each of those files. When that run succeeds, the build
      succeeds and `$out` is a directory holding `BLOCKED`, the list of those
      files. When it fails, the build fails: the document has errors the files
      do not cause, which the first run's log cannot show, since a tool that
      failed (bibtex on a broken `.bib`) writes nothing there. A document that
      reads none of them gives `$out/<name>.pdf` as usual.
    A document that carries such a file without reading it builds either way.
  _sourceLocation (string or null, optional, default null):
    Path of `src` inside the flake that declares it. It lets
    `passthru.buildInPlace` find the working tree's copy of the source from the
    checkout alone: below the top-level directory of the git checkout it is run
    in, which is where the flake is taken to be; with null the script takes the
    source directory as its argument.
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
              The output PDF will be available as `$out`. `passthru` carries
              `buildInPlace`, a program that builds the same document from a
              working tree: `nix run .#<package> -- [<source dir>] [<output PDF>]`.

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
  unavailableSources ? "fail",
  _sourceLocation ? null,
  ...
}:
with lib;
let
  fixedName =
    if pkgs.lib.strings.hasSuffix ".pdf" name
    then name
    else "${name}.pdf";
  packageName = removeSuffix ".pdf" fixedName;
  chosenStdenv = args.stdenv or pkgs.stdenvNoCC;

  # What the default phases do with a file LaTeX read but the build did not
  # have. Anything but these two is a typo in a caller, refused here.
  recordMode =
    if unavailableSources == "record"
    then true
    else if unavailableSources == "fail"
    then false
    else throw "mkLatexPdfDocument: unavailableSources is '${unavailableSources}', expected \"fail\" or \"record\" (document '${name}')";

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
  # Shell that the store build and the in-place build share, so the two cannot
  # drift: TeX's caches and search paths, the font cache, the font database,
  # and latexmk with this document's engine. Each caller sets HOME first and
  # runs it from the document's working directory.
  texSetup = ''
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
  '';

  fontDatabase = ''
    ${getExe' texEnv "luaotfload-tool"} --update --force
  '';

  # One line and no trailing newline: both callers append `|| rc=$?`.
  latexmkCommand = "${getExe' texEnv "latexmk"} -f -interaction=nonstopmode -pdf -${engine} -bibtex -jobname=output ${inputFile}";

  # What "record" mode puts in place of a file the build cannot read.
  standIns = "${./stand-ins}";

  # Runs after latexmk, in the working directory. Fills `unavailable` and
  # `asked`; in "record" mode runs latexmk once more with a stand-in in each
  # of those files and leaves `.latex-utils-blocked` behind for the install
  # phase when that run succeeds. Exits nonzero for every failure in "fail"
  # mode, and in "record" mode when the second run fails.
  reportUnavailableSources = ''
    source ${../lib/unavailableSources.sh}
    unavailable=""
    asked=""
    if [ -e output.log ]; then
      unavailable="$(latex_utils_unavailable)"
      asked="$(latex_utils_asked_for output.log "$unavailable")"
    fi
    if [ -n "$asked" ]; then
      echo "latex-utils: LaTeX read files whose content was not in the build's copy:" >&2
      while IFS= read -r file; do printf '  %s\n' "$file" >&2; done <<< "$asked"
      echo "A Nix build gets the tracked tree only, and git keeps the content of these outside it:" >&2
      echo "git-annex as a link into .git, git-lfs as a pointer file. A checkout has the content." >&2
      if [ "${unavailableSources}" = "record" ]; then
        # Nothing is missing once a stand-in stands in each file, so a second
        # run's exit status says whether anything else is wrong. It has to be
        # the status: a tool that fails, bibtex on a broken .bib for one,
        # writes nothing to the TeX log, and that first run reads exactly like
        # a document with nothing else the matter.
        while IFS= read -r file; do latex_utils_stand_in "${standIns}" "$file"; done <<< "$asked"
        status=0
        ${latexmkCommand} > stand-in.log 2>&1 || status=$?
        if [ "$status" -ne 0 ]; then
          echo "latex-utils: with a stand-in in place of each of those files the build still fails," >&2
          echo "so this document has errors of its own, which the files do not cause (latexmk exit $status)." >&2
          lines="$(latex_utils_error_lines output.log)"
          if [ -n "$lines" ]; then
            echo "TeX reported:" >&2
            printf '%s\n' "$lines" | sed 's/^/  /' >&2
          else
            echo "TeX reported no error line; a tool it called did. latexmk said, at the end:" >&2
            tail -n 15 stand-in.log | sed 's/^/  /' >&2
          fi
          # What a bibliography tool wrote to its own log.
          for blg in *.blg; do
            [ -e "$blg" ] || continue
            grep -iE 'illegal|error|could not open|found no' "$blg" | head -n 5 | sed "s/^/  $blg: /" >&2 || true
          done
          exit 1
        fi
        printf '%s\n' "$asked" > .latex-utils-blocked
        # The first run's status is what those files made it; from here on the
        # build succeeds.
        rc=0
        echo "latex-utils: recorded as blocked on those files. With stand-ins in their place the document builds;" >&2
        echo "the content of those files is not verified." >&2
      else
        echo "Build the document from the working tree, where that content is:" >&2
        echo "  nix run .#${packageName}" >&2
        exit 1
      fi
    elif [ "$rc" -ne 0 ] && [ -n "$unavailable" ]; then
      echo "latex-utils: these files in the source have no content in the build's copy. LaTeX did not" >&2
      echo "read them, so they are not the cause of this failure:" >&2
      while IFS= read -r file; do printf '  %s\n' "$file" >&2; done <<< "$unavailable"
    fi
  '';

  # Builds the document from a working tree instead of the store copy. TeX
  # runs on a scratch copy of the source, so the tree is never written to and
  # no file in it has to change for the build to see its content: a git-annex
  # link is replaced in the copy by the content its own target names, and a
  # git-lfs pointer by the content its oid names.
  buildInPlace = pkgs.writeShellScriptBin packageName ''
    set -euo pipefail
    # Every tool this program runs is named here, so nothing is borrowed from
    # the caller's PATH: `nix run` leaves the default directories on it, which
    # on a NixOS container hold no sed or grep, and the pointer search below
    # would then find nothing and fail without a word. The TeX Live
    # environment's wrappers come from the same store path as the Nix build's.
    export PATH=${texEnv}/bin:${lib.makeBinPath [pkgs.coreutils pkgs.findutils pkgs.gnused pkgs.gnugrep pkgs.git pkgs.qpdf pkgs.jq]}:"''${PATH:-}"

    location="${
      if _sourceLocation == null
      then ""
      else _sourceLocation
    }"
    usage() {
      cat >&2 <<USAGE
    usage: nix run .#${packageName} -- [<source directory>] [<output PDF>]

    Builds ${fixedName} from a working tree, with the TeX Live environment of the
    Nix build. Content that a Nix build cannot see (git-annex and git-lfs files)
    is read from the repository, so the result is the complete document.
    USAGE
      if [ "$location" = "." ]; then
        echo "The source directory defaults to the checkout itself." >&2
      elif [ -n "$location" ]; then
        echo "The source directory defaults to <checkout>/$location." >&2
      else
        echo "Pass the source directory: this one is not inside the flake that builds it." >&2
      fi
      echo "The output defaults to ./result-${packageName}.pdf, in the current directory." >&2
    }
    [ "$#" -le 2 ] || { usage; exit 64; }
    # A relative output path is relative to the directory this is run in, so it
    # is made absolute here: the build itself runs in the scratch copy.
    output="''${2:-result-${packageName}.pdf}"
    case "$output" in /*) ;; *) output="$PWD/$output" ;; esac
    if [ "$#" -ge 1 ]; then
      sourceDir="''${1%/}"
    elif [ -n "$location" ]; then
      root="$(git rev-parse --show-toplevel 2>/dev/null || true)"
      [ -n "$root" ] || { echo "latex-utils: not inside a git checkout. Pass the source directory." >&2; exit 64; }
      sourceDir="$root/$location"
    else
      usage
      exit 64
    fi
    [ -d "$sourceDir" ] || { echo "latex-utils: no source directory at $sourceDir" >&2; exit 66; }
    sourceDir="$(cd "$sourceDir" && pwd -P)"

    work="$(mktemp -d)"
    trap 'rm -rf "$work"' EXIT
    copy="$work/source"
    mkdir "$copy"
    # Everything in the source, entry by entry, but not `.git`: a source that
    # is a repository's own directory would otherwise copy its whole object
    # store. The annex and git-lfs objects are read from the repository below,
    # not from the copy. A clone where the file system can make one, which on
    # APFS is most of the copy, and elsewhere a plain copy. Links are copied as
    # links, so an annex link stays one.
    for entry in "$sourceDir"/* "$sourceDir"/.[!.]* "$sourceDir"/..?*; do
      [ -e "$entry" ] || [ -L "$entry" ] || continue
      name="$(basename "$entry")"
      [ "$name" = ".git" ] && continue
      if ! cp -RcP "$entry" "$copy/" 2>/dev/null; then
        rm -rf "$copy/$name"
        cp -RP "$entry" "$copy/"
      fi
    done

    # Content git keeps outside the tracked tree is found again in the copy,
    # each file by what the checkout still knows about it: a git-annex link by
    # its target, a git-lfs pointer by its oid. Both object stores hang off the
    # common git directory, which linked worktrees share.
    objects=""
    top=""
    if top="$(git -C "$sourceDir" rev-parse --show-toplevel 2>/dev/null)"; then
      objects="$(cd "$top" && git rev-parse --git-common-dir 2>/dev/null || true)"
      case "$objects" in /*) ;; *) objects="$top/$objects" ;; esac
    fi
    # Path of the source directory from the repository root, with its trailing
    # slash, for the fetch commands; so it is empty when the source is the root
    # itself, is not below the root, or there is no repository.
    fromRoot=""
    if [ -n "$top" ]; then
      fromRoot="''${sourceDir#"$top"/}"
      if [ "$fromRoot" = "$sourceDir" ]; then fromRoot=""; else fromRoot="$fromRoot/"; fi
    fi
    unfetchedAnnex="$work/unfetched-annex"
    unfetchedLfs="$work/unfetched-lfs"
    : > "$unfetchedAnnex"
    : > "$unfetchedLfs"
    # git-annex: a relative link into .git/annex/objects, which in the copy
    # points at nothing.
    while IFS= read -r -d $'\0' link; do
      [ -e "$link" ] && continue
      target="$(readlink "$link")"
      case "$target" in
        */annex/objects/*) ;;
        *) continue ;;
      esac
      key="''${target#*/annex/}"
      if [ -n "$objects" ] && [ -e "$objects/annex/$key" ]; then
        rm "$link"
        cp "$objects/annex/$key" "$link"
      else
        printf '%s\n' "''${link#"$copy"/}" >> "$unfetchedAnnex"
      fi
    done < <(find "$copy" -type l -print0)
    # git-lfs: a file whose content was not fetched is a pointer, a few lines of
    # text whose oid line names the content. `grep -l` ends each name with a
    # newline, so these are read a line at a time.
    while IFS= read -r pointer; do
      oid="$(sed -n 's/^oid sha256://p' "$pointer" | head -1)"
      object="$objects/lfs/objects/''${oid:0:2}/''${oid:2:2}/$oid"
      if [ -n "$objects" ] && [ -n "$oid" ] && [ -e "$object" ]; then
        cp "$object" "$pointer"
      else
        printf '%s\n' "''${pointer#"$copy"/}" >> "$unfetchedLfs"
      fi
    done < <(find "$copy" -type f -size -4096c -exec grep -lE '^version https://git-lfs\.github\.com/spec/v1' {} +)

    export HOME="$work/home"
    # The store build's dates are the same on every machine: a build's clock
    # is UTC, and SOURCE_DATE_EPOCH is 315532800, which stdenv's setup falls
    # back to and leaves alone when the caller set it. The same here, so the
    # PDF is the store build's plus the files it could not read, and two runs
    # give the same bytes. A caller who sets either variable gets that date.
    export SOURCE_DATE_EPOCH="''${SOURCE_DATE_EPOCH:-315532800}"
    export TZ="''${TZ:-UTC}"
    mkdir -p "$HOME"
    ${texSetup}
    cd "$copy/${workingDirectory}"
    # TeX wraps log lines, which can cut a long file name out of an error line.
    export max_print_line=1000
    ${fontDatabase}
    status=0
    ${latexmkCommand} || status=$?
    if [ "$status" -ne 0 ]; then
      if [ -s "$unfetchedAnnex" ]; then
        echo "latex-utils: this repository has no content for these git-annex files. Fetch it and build again:" >&2
        while IFS= read -r file; do echo "  git annex get -- \"$fromRoot$file\"" >&2; done < "$unfetchedAnnex"
      fi
      if [ -s "$unfetchedLfs" ]; then
        echo "latex-utils: these git-lfs files are still pointers here. Fetch their content and build again:" >&2
        while IFS= read -r file; do echo "  git lfs pull --include=\"$fromRoot$file\"" >&2; done < "$unfetchedLfs"
      fi
      exit "$status"
    fi

    mkdir -p "$(dirname "$output")"
    # The file latexmk wrote, which is `output.pdf` whatever `outputPath` says:
    # the command above pins the job name, as the store build's does.
    ${finalizePdf.script {
      input = "output.pdf";
      output = "$output";
    }}
    echo "$output"
  '';
in
  chosenStdenv.mkDerivation {
    inherit src;
    name = fixedName;

    passthru = {
      inherit additionalTexInputs buildInPlace;
      # Where `src` sits in a checkout, for the in-place build (null if unknown).
      sourceLocation = _sourceLocation;
    };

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
        ${texSetup}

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

        # TeX wraps log lines, which can cut a long file name out of an error line.
        export max_print_line=1000
        ${fontDatabase}

        set +e
        rc=0
        ${latexmkCommand} || rc=$?
        set -e
        ${reportUnavailableSources}
        if [ "$rc" -ne 0 ]; then exit "$rc"; fi
      '';

    installPhase =
      args.installPhase
      or (
        if recordMode
        then ''
          mkdir -p "$out"
          if [ -e .latex-utils-blocked ]; then
            cp .latex-utils-blocked "$out/BLOCKED"
          else
            ${finalizePdf.script {
            input = "output.pdf";
            output = "$out/${fixedName}";
          }}
          fi
        ''
        else (finalizePdf.script {input = "output.pdf";})
      );
  }
