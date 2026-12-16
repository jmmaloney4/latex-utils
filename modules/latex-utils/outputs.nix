{
  config,
  lib,
  pkgs,
  processedDocuments,
  notebooks,
  enableVSCode,
  flakeCheck,
  # Document processing outputs
  mkDoc,
  mkNotebook,
  # TeX environment outputs
  unifiedPackages,
  unifiedTexShell,
  # VSCode integration outputs
  vscodeIntegration,
  latexUtilsVSCodeFragment,
  vscodeSettingsCustomApp,
}: let
  pdfFileName = name:
    if lib.hasSuffix ".pdf" name
    then name
    else "${name}.pdf";

  # Every document of every kind, LaTeX first so existing consumers keep their
  # `default`. `build` is lazy: nothing is built or even instantiated until a
  # package is forced. LaTeX documents arrive already processed, each with the
  # package set its build uses, so `mkDoc` gets the record as is.
  #
  # A LaTeX document has three builds: `build`, the package, from the store
  # copy; `check`, the same build in "record" mode for the flake check; and
  # `inPlace`, a program that builds it from a working tree. A file a Nix
  # build cannot see (git-annex content) fails the first, is named by the
  # second, and is read by the third (ADR 017). A notebook is executed, not
  # typeset from a tree, so it has the package build only.
  allEntries =
    map (processed: let
      built = mkDoc processed;
    in {
      kind = "documents";
      inherit (processed.doc) name;
      packageName = lib.removeSuffix ".pdf" processed.doc.name;
      # Unchanged from before notebooks existed: the aggregate copies a
      # LaTeX document under its declared name.
      fileName = processed.doc.name;
      build = built.build;
      check = built.check;
      inPlace = built.build.buildInPlace;
    })
    processedDocuments
    ++ map (nb: {
      kind = "notebooks";
      inherit (nb) name;
      packageName = lib.removeSuffix ".pdf" nb.name;
      fileName = pdfFileName nb.name;
      build = mkNotebook nb;
      check = null;
      inPlace = null;
    })
    notebooks;

  # A notebook is executed, not typeset from a tree, so it has neither a check
  # build nor an app.
  latexOnly = builtins.filter (e: e.kind == "documents");

  # Illegal states are refused here, once, over the combined list. They can
  # not be spelled in the option types (a notebook has no `inputFile`), but
  # these can only be seen across entries, against the module's own package
  # names, or in the value of `src`.
  collisionProblems = let
    byPackage = lib.groupBy (e: e.packageName) allEntries;
    colliding = lib.filterAttrs (_: es: builtins.length es > 1) byPackage;
  in
    lib.mapAttrsToList (
      pkg: es: "entries ${lib.concatMapStringsSep " and " (e: "'${e.name}' (latex-utils.${e.kind})") es} all map to the package name '${pkg}'; package names must be unique across latex-utils.documents and latex-utils.notebooks"
    )
    colliding;

  # Package names the module itself defines. A document with one of these names
  # would be silently shadowed by the `//` merge in `packages` below.
  reservedNames =
    builtins.attrNames (unifiedPackages // vscodeIntegration)
    ++ ["documents" "default"];

  reservedProblems =
    map (
      e: "'${e.name}' (latex-utils.${e.kind}) maps to the package name '${e.packageName}', which latex-utils reserves for its own package (reserved: ${lib.concatStringsSep ", " reservedNames}); rename it"
    )
    (builtins.filter (e: builtins.elem e.packageName reservedNames) allEntries);

  notebookSrcProblems =
    map (
      nb: "latex-utils.notebooks entry '${nb.name}' has src '${toString nb.src}', which is not a .md file; notebooks must be MyST markdown, and the path (or store-path name, for builtins.path / writeText) must end in .md"
    )
    (builtins.filter (nb: !(lib.hasSuffix ".md" (toString nb.src))) notebooks);

  # Apps the module defines itself, apart from the per-document ones. A
  # document named after one would be shadowed in `apps`, as a package name is
  # in `packages`.
  moduleApps = {
    vscode-settings-custom = vscodeSettingsCustomApp;
  };

  reservedAppNames = builtins.attrNames moduleApps;

  appProblems =
    map (
      e: "'${e.name}' (latex-utils.${e.kind}) maps to the app name '${e.packageName}', which latex-utils reserves for its own app (reserved: ${lib.concatStringsSep ", " reservedAppNames}); rename it"
    )
    (builtins.filter (e: builtins.elem e.packageName reservedAppNames) (latexOnly allEntries));

  problems = collisionProblems ++ reservedProblems ++ notebookSrcProblems ++ appProblems;

  entries =
    if problems == []
    then allEntries
    else throw ("latex-utils: " + lib.concatStringsSep "\nlatex-utils: " problems);

  # Create document packages
  docPkgs = builtins.listToAttrs (map (e: {
      name = e.packageName;
      value = e.build;
    })
    entries);

  # Check: build every document and notebook. A LaTeX document is built in
  # "record" mode, so one whose source holds files a Nix build cannot see
  # (git-annex content) passes and is named in the report with those files,
  # while any other error still fails the build (ADR 017). The report is the
  # check's output, so `nix flake check -L` prints it. Each failure here says
  # what it found: a `test` on its own under `set -e` ends the build in
  # silence.
  latexCheck = pkgs.runCommand "latex-check" {} ''
    set -euo pipefail
    mkdir -p "$out"
    report="$out/report"
    : > "$report"
    ${lib.concatMapStrings (e:
      if e.kind == "notebooks"
      then ''
        test -s "${e.build}" || { echo "latex-utils: the build of '${e.fileName}' produced no PDF" >&2; exit 1; }
      ''
      else ''
        if [ -e "${e.check}/BLOCKED" ]; then
          {
            echo "${e.fileName}: not verified. LaTeX reads files that a Nix build cannot see:"
            sed 's/^/  /' "${e.check}/BLOCKED"
          } >> "$report"
        else
          # A check build's `$out` is a directory, and the PDF in it carries
          # the build's name, not the document's.
          test -s "${e.check}/${pdfFileName e.check.name}" || { echo "latex-utils: the check build of '${e.fileName}' produced no PDF at '${pdfFileName e.check.name}' and recorded nothing as blocking it" >&2; exit 1; }
        fi
      '')
    entries}
    cat "$report"
  '';

  # One app per LaTeX document: `nix run .#<package>` builds it from the
  # working tree, which is the only place a Nix build cannot see is readable.
  # The list is `entries`, not `allEntries`: forcing `apps` must refuse a
  # document that takes the module's own app name, which would otherwise be
  # shadowed here without a word.
  documentApps = builtins.listToAttrs (map (e: {
      name = e.packageName;
      value = {
        type = "app";
        program = "${e.inPlace}/bin/${e.packageName}";
        meta.description = "Build ${e.fileName} from the working tree";
      };
    })
    (latexOnly entries));

  # Aggregate package that builds all documents
  documentsPackage = lib.optionalAttrs (entries != []) {
    documents = pkgs.runCommand "latex-documents" {} ''
      mkdir -p $out
      ${lib.concatMapStrings (e: ''
          cp "${e.build}" "$out/${e.fileName}"
        '')
        entries}
    '';
  };
in {
  # Per-System derivations that will be transposed to outputs.latex-utils.${system}.*
  # These are accessible within perSystem as config.latex-utils.*
  latex-utils = {
    unifiedTexShell = unifiedTexShell;
    vscodeShell = latexUtilsVSCodeFragment;
  };

  # Standard flake-parts outputs (automatically per-system)
  packages =
    docPkgs
    // unifiedPackages
    // vscodeIntegration
    // documentsPackage
    // (
      if entries != []
      then {default = (builtins.head entries).build;}
      else {}
    );

  # Complete devShell using standard flake-parts devShells transposition
  devShells = lib.optionalAttrs enableVSCode {
    latex-utils = pkgs.mkShell {
      name = "latex-utils-devshell";
      inputsFrom = [config.latex-utils.vscodeShell]; # Use config.latex-utils.vscodeShell
    };
  };

  checks = lib.optionalAttrs flakeCheck {
    latex = latexCheck;
  };

  apps = moduleApps // documentApps;
}
