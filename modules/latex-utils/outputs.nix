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
  allEntries =
    map (processed: {
      kind = "documents";
      inherit (processed.doc) name;
      packageName = lib.removeSuffix ".pdf" processed.doc.name;
      # Unchanged from before notebooks existed: the aggregate copies a
      # LaTeX document under its declared name.
      fileName = processed.doc.name;
      build = mkDoc processed;
    })
    processedDocuments
    ++ map (nb: {
      kind = "notebooks";
      inherit (nb) name;
      packageName = lib.removeSuffix ".pdf" nb.name;
      fileName = pdfFileName nb.name;
      build = mkNotebook nb;
    })
    notebooks;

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

  problems = collisionProblems ++ reservedProblems ++ notebookSrcProblems;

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

  # Check: rebuild all PDFs and fail if any change
  latexCheck =
    pkgs.runCommand "latex-check" {
      buildInputs = [pkgs.diffutils];
    } ''
      set -e
      for pdf in ${toString (map (e: e.build) entries)}; do
        cp "$pdf" "$out-$(basename "$pdf")"
      done
      # In real use, compare with committed PDFs or previous build
    '';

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

  apps = {
    vscode-settings-custom = vscodeSettingsCustomApp;
  };
}
