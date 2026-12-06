{
  pkgs,
  lib,
  documents,
  notebooks,
  moduleExtraTexPackages,
  moduleCommonAdditionalSources ? [],
  engine ? "lualatex",
}: let
  # Import helpers
  findLatexFiles = import ../../lib/findLatexFiles.nix {inherit pkgs lib;};
  findLatexPackages = import ../../lib/findLatexPackages.nix {inherit pkgs lib;};
  normalizeHelpers = import ../../lib/normalizeExtraTexPackages.nix {inherit pkgs lib;};

  collectAncestorDirectories = rootPath: currentPath:
    if currentPath == rootPath
    then [rootPath]
    else if !(lib.hasPrefix "${rootPath}/" currentPath)
    then [rootPath]
    else let
      parentPath = builtins.dirOf currentPath;
    in
      [currentPath]
      ++ (
        if parentPath == currentPath
        then []
        else collectAncestorDirectories rootPath parentPath
      );

  # First, normalize module-level extraTexPackages (once)
  # For module-level, we don't have discovered packages yet, so pass empty attrset
  moduleExtraPackagesNormalized = lib.addErrorContext "while normalizing module-level extraTexPackages" (
    normalizeHelpers.normalizeExtraTexPackages {
      extraTexPackages = moduleExtraTexPackages;
      discoveredPackages = {}; # No discovered packages at module level
    }
  );

  # Process each document to get its discovered and extra packages
  processedDocuments =
    map (doc: let
      documentAdditionalSources = doc.additionalSources or [];
      commonAdditionalSources = moduleCommonAdditionalSources;
      workingDirectory = doc.workingDirectory or ".";
      documentSearchPaths = findLatexFiles {
        basePath = "${doc.src}/${workingDirectory}";
      };
      additionalSourceFilesByRoot =
        (map
          (rootPath: {
            inherit rootPath;
            files = findLatexFiles {
              basePath = rootPath;
            };
            # Search-path only, never scanned for packages: styles, bibliography
            # databases and bibliography styles can sit in directories that hold
            # no .tex/.cls file, and kpathsea still has to find them there.
            resourceFiles = findLatexFiles {
              basePath = rootPath;
              extensions = [".sty" ".bib" ".bst"];
            };
          })
          (map toString documentAdditionalSources))
        ++ (map
          (rootPath: {
            inherit rootPath;
            files = findLatexFiles {
              basePath = rootPath;
            };
            # Search-path only, never scanned for packages: styles, bibliography
            # databases and bibliography styles can sit in directories that hold
            # no .tex/.cls file, and kpathsea still has to find them there.
            resourceFiles = findLatexFiles {
              basePath = rootPath;
              extensions = [".sty" ".bib" ".bst"];
            };
          })
          (map toString commonAdditionalSources));
      additionalTexInputDirectories = lib.lists.unique (
        builtins.concatLists (
          map
          (entry:
            [entry.rootPath]
            ++ builtins.concatLists (
              map (filePath: collectAncestorDirectories entry.rootPath (builtins.dirOf filePath)) (entry.files ++ entry.resourceFiles)
            ))
          additionalSourceFilesByRoot
        )
      );
      orderedAdditionalSearchPaths = builtins.concatLists (
        map
        (entry: let
          searchDirectoriesForEntry = lib.lists.unique (
            [entry.rootPath]
            ++ builtins.concatLists (
              map (filePath: collectAncestorDirectories entry.rootPath (builtins.dirOf filePath)) entry.files
            )
          );
        in
          builtins.concatLists (
            map
            (searchDirectory:
              builtins.filter (
                filePath:
                  filePath == searchDirectory || builtins.dirOf filePath == searchDirectory
              )
              entry.files)
            searchDirectoriesForEntry
          ))
        additionalSourceFilesByRoot
      );

      # Get all LaTeX files for this document in the same effective precedence
      # order as the build: workingDirectory first, then TEXINPUTS directories.
      searchPaths = lib.lists.unique (documentSearchPaths ++ orderedAdditionalSearchPaths);

      # Extract packages from each file with better error handling
      discovered =
        builtins.foldl' (a: b: a // b) {}
        (map
          (p: let
            pathStr = toString p;
            contextMsg = "while discovering packages in ${pathStr} for document ${doc.name}";
            rawDiscovered =
              if (builtins.pathExists p)
              then let
                contents = builtins.readFile p;
              in
                findLatexPackages {fileContents = contents;}
              else lib.warn "LaTeX file ${pathStr} not found for document ${doc.name}" {};
          in
            lib.addErrorContext contextMsg rawDiscovered)
          (lib.lists.unique searchPaths));

      # Normalize document-specific extraTexPackages
      # Pass discovered packages for function-type extraTexPackages
      docExtraPackagesNormalized = lib.addErrorContext "while normalizing extraTexPackages for document ${doc.name}" (
        normalizeHelpers.normalizeExtraTexPackages {
          extraTexPackages = doc.extraTexPackages or [];
          discoveredPackages = discovered;
        }
      );

      # Merge module-level and document-level extra packages
      # Document-level takes precedence
      mergedExtraPackages = moduleExtraPackagesNormalized // docExtraPackagesNormalized;
    in {
      inherit doc;
      discovered = discovered;
      extraNormalized = mergedExtraPackages;
      additionalTexInputDirectories = additionalTexInputDirectories;
    })
    documents;

  # Collect all discovered packages from all documents
  allDiscoveredPackages =
    lib.lists.foldl (
      acc: processedDoc:
        acc // processedDoc.discovered
    ) {}
    processedDocuments;

  # Collect all extra packages (including module-level)
  # Module-level packages are already included in each document's extraNormalized
  allExtraPackagesAttrs =
    lib.lists.foldl (
      acc: processedDoc:
        acc // processedDoc.extraNormalized
    ) {}
    processedDocuments;

  # Notebooks: no source scanning (their TeX comes from nbconvert's template,
  # not from \usepackage lines), so extras are module-level merged with
  # notebook-level, notebook wins.
  notebookExtraPackages = nb:
    moduleExtraPackagesNormalized
    // lib.addErrorContext "while normalizing extraTexPackages for notebook ${nb.name}" (
      normalizeHelpers.normalizeExtraTexPackages {
        extraTexPackages = nb.extraTexPackages;
        discoveredPackages = {};
      }
    );

  processedNotebooks =
    map (nb: {
      inherit nb;
      extraNormalized = notebookExtraPackages nb;
    })
    notebooks;

  allNotebookExtraPackagesAttrs =
    lib.lists.foldl (acc: p: acc // p.extraNormalized) {} processedNotebooks;

  # The nbconvert slice reaches the unified env only when a notebook is
  # declared, so consumers with no notebooks see no change.
  nbconvertSlice =
    lib.optionalAttrs (notebooks != [])
    (import ../../lib/nbconvertTexPackages.nix {inherit pkgs;});

  # For the unified environment, also ensure module-level packages are included
  # (in case there are no documents)
  # Rightmost wins: the stock nbconvert slice comes first so that any
  # consumer-supplied extra with the same key overrides it, as everywhere else.
  unifiedAdditionalPackages =
    nbconvertSlice
    // moduleExtraPackagesNormalized
    // allDiscoveredPackages
    // allExtraPackagesAttrs
    // allNotebookExtraPackagesAttrs;
in {
  inherit
    processedDocuments
    processedNotebooks
    allDiscoveredPackages
    allExtraPackagesAttrs
    unifiedAdditionalPackages
    moduleExtraPackagesNormalized
    ;

  # Helper function to create document packages
  mkDoc = doc: let
    processedDoc = lib.lists.findFirst (p: p.doc == doc) null processedDocuments;
    extraPackagesForDoc =
      if processedDoc != null
      then processedDoc.extraNormalized
      else {};
    additionalTexInputDirectories =
      if processedDoc != null
      then processedDoc.additionalTexInputDirectories
      else [];
  in
    (pkgs.callPackage ../../lib/mkLatexPdfDocument.nix {}) (doc
      // {
        # Pass pre-normalized packages under a different parameter name
        # to avoid double-normalization
        _preNormalizedExtraPackages = extraPackagesForDoc;
        _additionalTexInputs = additionalTexInputDirectories;
        engine = engine;
        # Don't pass extraTexPackages - let mkLatexPdfDocument use the raw one if needed
      });

  # Helper function to create notebook packages
  mkNotebook = nb:
    (import ../../lib/mkMystPdfDocument.nix {inherit pkgs lib;}) {
      inherit (nb) name src pythonPackages hideInputTags;
      _preNormalizedExtraPackages = notebookExtraPackages nb;
    };
}
