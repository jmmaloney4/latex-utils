{
  pkgs,
  lib,
  documents,
  notebooks,
  moduleExtraTexPackages,
  moduleCommonAdditionalSources ? [],
  engine ? "lualatex",
  # Store path of the flake that declares the documents, when known. It is
  # what tells a document's in-place build where its source sits in a checkout.
  flakeRoot ? null,
}: let
  # Import helpers
  findLatexFiles = import ../../lib/findLatexFiles.nix {inherit pkgs lib;};
  findLatexPackages = import ../../lib/findLatexPackages.nix {inherit pkgs lib;};
  normalizeHelpers = import ../../lib/normalizeExtraTexPackages.nix {inherit pkgs lib;};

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
      workingDirectory = doc.workingDirectory or ".";
      documentSearchPaths = findLatexFiles {
        basePath = "${doc.src}/${workingDirectory}";
      };
      # Document roots first, then module-wide ones. kpathsea takes the first
      # match, so a document's own root can override a shared class.
      additionalSourceRoots = (doc.additionalSources or []) ++ moduleCommonAdditionalSources;
      # Shared roots are scanned for packages too (a shared .cls pulls in its
      # own \RequirePackage set), in the same precedence order as the build.
      additionalSearchPaths =
        builtins.concatMap (root: findLatexFiles {basePath = "${root}";}) additionalSourceRoots;
      searchPaths = lib.lists.unique (documentSearchPaths ++ additionalSearchPaths);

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
      # Everything this document's build gets on top of the base set: what its
      # sources load, then the declared extras (an extra wins on a shared name).
      # `mkDoc` hands this to `mkLatexPdfDocument` as `_preNormalizedExtraPackages`,
      # which switches the builder's own scan off, so this is the only route by
      # which a discovered package reaches a document build (ADR 016).
      packages = discovered // mergedExtraPackages;
      inherit additionalSourceRoots;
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

  # Path of a document's `src` inside the flake that declares it, or null when
  # `src` is not below the flake root (a store path, another flake, a
  # derivation): then the in-place build takes the source directory as its
  # argument instead of finding it in the checkout. A document whose source is
  # the flake's own directory, `src = ./.`, as in the template, is located at
  # ".".
  sourceLocation = doc: let
    source = toString doc.src;
  in
    if flakeRoot == null
    then null
    else if source == flakeRoot
    then "."
    else if lib.hasPrefix "${flakeRoot}/" source
    then lib.removePrefix "${flakeRoot}/" source
    else null;
in {
  inherit
    processedDocuments
    processedNotebooks
    allDiscoveredPackages
    allExtraPackagesAttrs
    unifiedAdditionalPackages
    moduleExtraPackagesNormalized
    sourceLocation
    ;

  # Creates a document package from its processed record. It takes the record,
  # not the bare document, so that the package set is the one computed beside
  # the document and cannot be looked up, and so missed, between here and
  # `processedDocuments` (ADR 016).
  #
  # Evaluating the result forces this document's source scan: its TeX
  # environment depends on what the scan finds. A root that is a derivation is
  # then realised at evaluation time, which an evaluation that cannot build (a
  # sandboxed test) cannot do.
  #
  # `check` builds the same document in "record" mode for the flake check: a
  # file LaTeX reads whose content a Nix build cannot see (git-annex and
  # git-lfs files) is recorded instead of failing the build (ADR 017).
  mkDoc = processedDoc: let
    builderArgs =
      processedDoc.doc
      // {
        # Already normalized, so the builder neither normalizes nor scans.
        # A raw `extraTexPackages` on the document reaches the builder too and
        # is ignored in favour of this.
        _preNormalizedExtraPackages = processedDoc.packages;
        _additionalTexInputs = processedDoc.additionalSourceRoots;
        engine = engine;
        _sourceLocation = sourceLocation processedDoc.doc;
      };
  in {
    build = (pkgs.callPackage ../../lib/mkLatexPdfDocument.nix {}) builderArgs;
    check = (pkgs.callPackage ../../lib/mkLatexPdfDocument.nix {}) (builderArgs
      // {
        name = "check-${processedDoc.doc.name}";
        unavailableSources = "record";
      });
  };

  # Helper function to create notebook packages
  mkNotebook = nb:
    (import ../../lib/mkMystPdfDocument.nix {inherit pkgs lib;}) {
      inherit (nb) name src pythonPackages hideInputTags;
      _preNormalizedExtraPackages = notebookExtraPackages nb;
    };
}
