# ADR 016: A Document's Build Uses One Package Set, Computed Beside the Document

*Date:* 2026-12-16
*Status:* accepted

## Context

latex-utils promises (README, "Automatic Package Discovery") to read
`\usepackage{…}` and `% CTAN:` lines from a document's sources and include
the TeX Live packages they name. Since commit `2da904a` (ADR 014,
2026-05-06) that has been false for every document built through the module.

- `modules/latex-utils/document-processing.nix` scans each document's sources
  and records the result as `discovered`.
- `mkDoc` handed `mkLatexPdfDocument` the document's *declared* extras only
  (`extraNormalized`), as `_preNormalizedExtraPackages`.
- ADR 014 made `mkLatexPdfDocument` skip its own scan whenever it is given
  `_preNormalizedExtraPackages`. Before that commit the builder's scan was
  what actually fed the build, so the module's omission was invisible.

ADR 014 justified the guard with the premise that "the module already merged
`discovered` into `_preNormalizedExtraPackages`". It never did. ADR 014 also
dropped the end-to-end test as low risk, which is how the defect reached
every consumer.

Evidence, from a consumer derivation (`jmmaloney4/garden`,
`math828-on-triangles-in-the-plane-paper.pdf`): the TeX environment contains
the declared extras (`beamer`, `paralist`, and what they pull in) and the base
set, and does not contain `braket` or `mathtools`, which `findLatexPackages`
returns for the same sources. The consumer's record of the symptom is twelve
hand fixes, one per document: garden#2476 (ten), garden#3681 (two).

Three things hid it:

1. The **unified** environment does include every discovered package
   (`unifiedAdditionalPackages`), so a build in the dev shell or from VS Code
   succeeds while `nix build .#<document>` fails.
2. A consumer's `nix flake check` evaluates document packages and does not
   build them.
3. `tests/documentLevelPackages.nix` re-implements the module's merge inside
   the test with `discovered` mocked to `{}`, so it could not disagree with
   the module.

The same hand-off had a second silent path: `mkDoc` found a document's
processed record by structural equality of the document value, and on a miss
substituted `{}` — a document that was never processed would build with no
packages at all and no error.

## Decision

1. **One package set per document, stated once.** Each record in
   `processedDocuments` carries `packages = discovered // moduleExtras // documentExtras`. It is everything that document's build gets on top of the
   base set, and an extra wins over a discovered package of the same name,
   which is the precedence `mkLatexPdfDocument` already used.

2. **`mkDoc` takes the processed record**, not the bare document, and passes
   `record.packages` as `_preNormalizedExtraPackages`. The equality lookup
   and its `{}` fallback are deleted. `outputs.nix` iterates
   `processedDocuments`.

3. **ADR 014's decision stands; its premise is corrected.** The builder still
   skips its own scan when given pre-normalized packages. That is now true in
   the way ADR 014 assumed: the caller does merge the discovered packages.

4. **Two tests guard the hand-off**, both through the real module code:

   - a nix-unit test, `tests/discoveredPackagesReachDocuments.nix`, that
     reads the package list off the document derivation's TeX environment;
   - a `checks` entry, `discovered-packages-e2e`, that builds a document
     through the flake module with no declared packages, and asserts in the
     PDF text that the package it loads took effect. The fixture typesets its
     marker only under `\ifdefined\braket`, so the text cannot appear unless
     the package is defined.

   Every source root these tests declare is a checked-in path, for the reason
   in Consequences. The two derivation-backed roots in
   `tests/composableSources.nix` become checked-in paths as well.

## Alternatives Considered

1. **Add `discovered //` to what `mkDoc` passes, change nothing else.**
   *Buys:* a one-line fix. *Costs:* the record keeps two parallel fields
   (`discovered`, `extraNormalized`) and every caller must remember to merge
   them, which is the trap ADR 014 fell into. The lookup by equality and its
   silent `{}` stay. Rejected: the illegal state stays expressible.
2. **Let the builder scan again** (remove the pre-normalized path).
   *Buys:* one scan site. *Costs:* ADR 014's reason returns for every caller
   of the builder: evaluating a derivation-backed `src` realises it at
   evaluation time, so the builder-level tests ADR 014 rewrote would fail in
   the sandbox again. And every source is scanned twice. Rejected.
3. **Drop discovery from per-document builds; require declarations.**
   *Buys:* one source of truth, the declaration. *Costs:* a breaking change
   for every consumer that relies on the documented behaviour (garden
   declares only part of what its documents load), and the scan has to exist
   anyway because the function form of `extraTexPackages` receives the
   discovered set. Rejected.
4. **The record carries `packages`; `mkDoc` consumes the record** (chosen).

## Consequences

- **Pros:**
  - The README's promise holds: a package a document's sources load is in
    that document's build.
  - A document's environment is what the unified environment would give that
    document alone, so a dev-shell build and `nix build .#<document>` no
    longer disagree.
  - A document cannot be built with a package set other than its own.
- **Cons:**
  - Every consumer document's TeX environment changes, so every document
    rebuilds once after upgrading.
  - `mkDoc` takes a different argument. It is internal to the module; the
    tests that call it are updated here.
  - **Evaluating a document's derivation now forces that document's source
    scan**, because its TeX environment depends on the result. Before, only
    the unified environment did. A scanned root that is a derivation is
    realised at evaluation time; an evaluation that cannot build, such as the
    sandboxed nix-unit check, cannot evaluate such a document and fails with
    the evaluator's own error. This is not avoidable while packages are
    chosen at evaluation time (Alternative 2), and it is what the unified
    environment already cost a dev shell.
  - Discovery scans the whole `src` directory, so a package loaded only by a
    sibling file (two documents sharing one directory) is included in both.
    That was already true of the unified environment.
- **Unchanged limitation:** a `\usepackage` name that is not a TeX Live
  attribute (`amssymb`, `tikz`, `subcaption`) is still skipped without a
  message, and the build fails later with `File '…' not found`. The fix is to
  declare the package that ships the file, or a `% CTAN:` marker.

Invalid states and where each lands:

| Input or state                                         | Tier                                                                                             |
| ------------------------------------------------------ | ------------------------------------------------------------------------------------------------ |
| A document build without a package its sources load    | cannot happen (the build uses `record.packages`)                                                 |
| `mkDoc` called for a document that was never processed | cannot be written (it takes a processed record)                                                  |
| `\usepackage` name that is not a TeX Live attribute    | build fails with `File '…' not found`; documented                                                |
| A declared extra and a discovered package share a name | the extra wins (precedence stated once, in `packages`)                                           |
| A scanned root that is a derivation                    | realised when the document derivation is evaluated; an evaluation that cannot build fails loudly |

## Technical Details

```nix
# document-processing.nix
in {
  inherit doc;
  discovered = discovered;                 # still exported: unified env, tests
  extraNormalized = mergedExtraPackages;   # still exported: unified env, tests
  packages = discovered // mergedExtraPackages;
  inherit additionalSourceRoots;
}

# before
mkDoc = doc: let
  processedDoc = lib.lists.findFirst (p: p.doc == doc) null processedDocuments;
  extraPackagesForDoc = if processedDoc != null then processedDoc.extraNormalized else {};
in mkLatexPdfDocument (doc // { _preNormalizedExtraPackages = extraPackagesForDoc; … });

# after
mkDoc = processedDoc:
  mkLatexPdfDocument (processedDoc.doc // {
    _preNormalizedExtraPackages = processedDoc.packages;
    …
  });
```

Measured before merging this change, with the new nix-unit assertion run
against both versions of the module and the same fixture
(`\usepackage{braket}`, nothing declared):

| Module             | `discovered ? braket` | `braket` in the document's TeX env |
| ------------------ | --------------------- | ---------------------------------- |
| before (`549a021`) | true                  | false                              |
| after              | true                  | true                               |

`checks.aarch64-darwin.nix-unit` on aarch64-darwin, 223 tests on `549a021`,
all passing. With this change and `tests/composableSources.nix` still on its
derivation-backed roots, 227 passed and
`composableSources.testSharedRootIsSearchedRecursively` failed: evaluating
that document's `buildPhase` reached the scan of a `writeTextDir` root, which
the sandboxed check cannot realise (`building using a diverted store is not supported on this platform`). With those roots as checked-in paths, all 228
pass.

The end-to-end check was measured both ways too. With `mkDoc` put back on
the declared extras, it fails: the document build stops on
`File 'braket.sty' not found` (latexmk exits nonzero under `-f`). With this
change it builds, and the PDF holds the marker.

## Reserved seams

None.

## Fog (do not build)

- Making an unresolvable `\usepackage` name loud at evaluation time. It needs
  the list of files `scheme-basic` ships, which lives in a derivation
  (`texlive.infra` tlpdb), so checking it at eval time would be
  import-from-derivation. Not worth it until the remaining per-name misses
  are more than an occasional one-line declaration.

## Task Breakdown

One PR in this repository, tracked in **→ latex-utils#113**: the change, the
two tests, this ADR, and the note on ADR 014. Consumer follow-up, in
`jmmaloney4/garden`: bump the pin, sweep every LaTeX document, and close
garden#2476.

## Supersedes / Dependencies

- amends: `014-lazy-source-scanning-and-sandbox-tests.md` (its "Why the guard
  doesn't break existing behavior" premise is corrected here; its decision
  stands)
- depends on: `001-module-level-packages-and-bug-fixes.md`
  (`_preNormalizedExtraPackages`)
