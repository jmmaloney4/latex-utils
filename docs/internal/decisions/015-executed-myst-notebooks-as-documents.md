# ADR 015: Executed MyST Notebooks as Documents

*Date:* 2026-12-05
*Status:* accepted

## Context

latex-utils turns a declared document into a Nix package whose output is a
PDF. Today the only source format is a LaTeX tree (`latex-utils.documents`,
built by `lib/mkLatexPdfDocument.nix`).

One consumer, `jmmaloney4/garden`, also builds PDFs from **executed MyST
notebooks**: Markdown files with `{code-cell}` fences that are run at build
time, so their figures and computed numbers come from the code and not from
hand-copied values. Garden does this with its own flake-parts module,
`nix/myst-nb.nix`, which ships four documents (STOR 305 homework solutions
and an office-hours outline). That module grew up beside latex-utils rather
than in it, and the cost shows up in three places:

1. **The output contract drifted.** latex-utils documents produce `$out` =
   the PDF file (`mv output.pdf $out` in `mkLatexPdfDocument.nix`). Garden's
   module produced `$out/<name>.pdf`, a directory, so `nix build .#<doc> && open result` opened a folder (fixed in garden#3670). Two modules each
   restated what a document package *is*, and they disagreed.
2. **The TeX Live knowledge lives in the wrong repo.** nbconvert's LaTeX
   template loads packages beyond `scheme-basic` (`adjustbox`, `tcolorbox`,
   `pdfcol`, `ucs`, …) and its PDF exporter runs `xelatex` by name. Garden
   hand-lists that set as "slice 3" of its curated TeX Live env
   (`nix/texlive-union.nix`, garden#2398), together with a check that
   builds a real notebook so template drift fails `nix flake check`. Which
   TeX packages a source format needs is exactly what latex-utils exists to
   know.
3. **Per-document workarounds for a template defect.** For a table with no
   caption, pandoc's LaTeX writer emits `\def\LTcaptype{none}` around a
   `longtable`. That needs a LaTeX counter named `none`. nbconvert 7.17.1's
   template does not define one, so the build fails with
   `No counter 'none' defined`. Two of garden's four notebooks
   (`hw-02`, `hw-04`) each start with `\newcounter{none}`. Each new notebook
   with a table rediscovers it (garden 55bb01515).

Garden's pipeline is proven on those four documents: `jupytext --execute`
(MyST `.md` → executed `.ipynb`), then `jupyter nbconvert --to pdf` with
`TagRemovePreprocessor` stripping the code of cells tagged `hide-input`.

### Terms

- **Document**: a declared entry that becomes one flake package whose
  output is a PDF file. Today the only kind is a LaTeX document.
- **Notebook document**: a document whose source is a MyST notebook that is
  executed during the build.
- **MyST notebook**: a Markdown file in Jupytext's `md:myst` format. Its
  YAML front matter names a kernel (`kernelspec`), and its code lives in
  `{code-cell}` fences.
- **Output contract**: what every document package guarantees. The
  package's `$out` *is* the PDF file. The package attribute name is the
  document `name` without `.pdf`. The document appears in the `documents`
  aggregate package (ADR 009). The PDF trailer `/ID` is deterministic
  (`mkLatexPdfDocument.nix`, #58).
- **nbconvert slice**: the TeX Live packages and engine that nbconvert's
  LaTeX template and PDF exporter need beyond `scheme-basic`.
- **Hidden input**: a code cell whose output is kept in the PDF while its
  source is dropped. It is selected by cell tag (`hide-input` by default).

## Decision

Add executed MyST notebooks to latex-utils as a second kind of document,
behind a new sibling option, and enforce the output contract in one place
for both kinds.

1. **New option `latex-utils.notebooks`**: a list, matching
   `latex-utils.documents`. Each entry has:

   - `name`: the output PDF name. `.pdf` is optional, and the package
     attribute is `name` without `.pdf`, as for LaTeX documents.
   - `src`: a single MyST `.md` file.
   - `pythonPackages`: a function `ps: [ … ]` picking from
     `pkgs.python3Packages`. Default `ps: [ps.numpy ps.scipy ps.matplotlib ps.pandas]`. jupytext, nbconvert, ipykernel and matplotlib-inline are
     always added.
   - `hideInputTags`: default `["hide-input"]`.
   - `extraTexPackages`: the same type and normalization as for LaTeX
     documents. It is merged with module-level `latex-utils.extraTexPackages`
     the same way.

   The option types for LaTeX documents and notebooks are separate
   submodules. A notebook cannot carry `inputFile` or `workingDirectory`, and
   a LaTeX document cannot carry `pythonPackages`.

2. **A new builder, `lib/mkMystPdfDocument.nix`**, alongside
   `mkLatexPdfDocument.nix`. It is exported from `lib` for flake-less use. It
   runs garden's proven pipeline: `jupytext --from md:myst --to ipynb --execute`, then `jupyter-nbconvert --to pdf` with
   `TagRemovePreprocessor`. It sets
   `MPLBACKEND=module://matplotlib_inline.backend_inline` and a writable
   `HOME`.

3. **latex-utils owns the nbconvert slice.** It becomes a named constant,
   `lib/nbconvertTexPackages.nix`, with the list and its provenance comment
   moved from garden's `texlive-union.nix`. Engine: `xelatex`, which is
   nbconvert's default `latex_command` and is not tied to
   `latex-utils.latexmk.engine`. That option configures latexmk for LaTeX
   documents and the dev shell. Each notebook builds in its own TeX env:
   `scheme-basic` + the latex-utils base set + the nbconvert slice +
   normalized extras. The unified env (`packages.texlive`, the dev-shell
   fragments) gains the nbconvert slice only when at least one notebook is
   declared. Consumers with no notebooks see no change.

4. **latex-utils ships a thin nbconvert template** that extends nbconvert's
   `latex` template. It adds only what nbconvert's template is missing for
   pandoc's current output, starting with the `none` counter, defined only
   if it does not already exist. Notebooks stop carrying
   `\newcounter{none}`.

5. **One chokepoint for the output contract.** A shared finalization step
   puts a single PDF at `$out` and strips and regenerates the trailer `/ID`
   (the existing qpdf round-trip, moved into a shared helper). Both builders
   end in it. `outputs.nix` builds `packages`, the `documents` aggregate and
   `default` from the combined list `documents ++ notebooks`. Existing
   consumers keep their `default`, because LaTeX documents come first.

6. **Refuse illegal states at evaluation time.** Two documents of any kind
   that map to the same package name are an assertion failure naming both.
   Today `listToAttrs` silently keeps the last one, and that is true for
   LaTeX documents already. A notebook `src` that is not a `.md` file is
   also an assertion failure.

## Alternatives Considered

### API shape: sibling option vs a tagged `documents` entry

1. **One `documents` list with a tagged entry**, for example
   `{ latex = { name; src; inputFile; … }; }` or
   `{ myst = { name; src; pythonPackages; … }; }` via `lib.types.attrTag`.
   *Buys:* one list and one concept ("a document"), and the tag makes it
   impossible to put a field on the wrong kind. *Costs:* every existing
   entry and every consumer must change shape (a breaking change), or the
   type must also accept the untagged legacy shape, which brings back the
   ambiguity the tag was meant to remove. `attrTag` also has rough edges in
   error messages and documentation rendering across the nixpkgs versions
   consumers pin. Rejected because it breaks every consumer to buy a
   guarantee that separate submodules already provide.
2. **Sibling `latex-utils.notebooks` option** (chosen). *Buys:* purely
   additive, so no consumer changes unless it declares a notebook. Fields
   that don't apply can't be written, because the two submodules are
   separate types. *Costs:* two lists to read instead of one. The rule that
   one name maps to one package now spans both lists, which is why the
   collision check runs over the combined list (Decision 6). The output
   contract itself is not duplicated, because both kinds feed one
   finalization step and one output assembly.

### Who owns the TeX environment for notebooks

1. **The consumer passes a `texlive` derivation** (garden would pass its
   union env). *Buys:* garden keeps one env for everything. *Costs:* the
   caller has to know nbconvert's template package set, which is the
   knowledge this ADR moves. The option would expose a choice the caller has
   no basis to make. Rejected.
2. **latex-utils owns the nbconvert slice** (chosen). Garden's slice 3 and
   its `myst-nb-union-smoke` check move here.

### Pipeline: `nbconvert --to pdf` vs `--to latex` + `mkLatexPdfDocument`

1. **Two stages:** nbconvert emits `.tex` and figure files, and
   `mkLatexPdfDocument` compiles them with latexmk. *Buys:* one TeX
   invocation path shared with LaTeX documents, and the engine follows
   `latexmk.engine`. *Costs:* unproven. nbconvert's template has
   engine-conditional branches (`iftex`) that only the xelatex path has
   exercised in garden. Figures must be staged as a source tree, and
   latexmk's dependency scan does not see them. This approach is the
   natural next step if engine choice becomes a real need (see Fog), and it
   needs a spike first.
2. **`nbconvert --to pdf`** (chosen). It is proven on four documents, and
   the shared finalization step already gives the parts of the output
   contract that matter (file at `$out`, deterministic `/ID`).

### Keep it in garden

Garden keeps `nix/myst-nb.nix`, and latex-utils documents the output
contract for other modules to follow. *Buys:* nothing to move. *Costs:* the
contract is enforced only by two modules agreeing, and that is the failure
that motivated this ADR. Rejected.

## Consequences

- **Pros:**
  - The output contract is defined once and enforced mechanically for every
    kind of document.
  - Notebook authors stop needing to know nbconvert's TeX package set, its
    engine, or the `none` counter workaround.
  - Name collisions are refused at eval time for LaTeX documents too.
  - Additive: consumers without notebooks are unaffected.
- **Cons:**
  - latex-utils takes on a Python/Jupyter build dependency, though only for
    consumers that declare notebooks, because the derivations are lazy.
  - Notebook builds run user code at build time. They are sandboxed like any
    other derivation, so a notebook that fetches from the network fails, and
    that is intended.
  - The nbconvert slice and the template extension can drift when nbconvert
    or pandoc are bumped. The notebook build check (Task 4) is the guard.

## Technical Details

Package layout:

```
lib/mkMystPdfDocument.nix          # builder (new)
lib/nbconvertTexPackages.nix       # nbconvert slice + provenance (new)
lib/finalizePdf.nix                # shared $out + deterministic /ID (extracted)
lib/nbconvert-template/            # thin template extending latex/ (new)
modules/latex-utils/types.nix      # notebookType (new submodule)
modules/latex-utils/options.nix    # latex-utils.notebooks
modules/latex-utils/outputs.nix    # packages/aggregate/default over documents ++ notebooks
modules/latex-utils/tex-environment.nix  # unified env gains slice iff notebooks != []
```

Consumer shape:

```nix
latex-utils.notebooks = [
  {
    name = "STOR305_HW04_2026_solutions.pdf";
    src = ./brain2/projects/stor-305-teaching-assistantship/homework/hw-04/STOR305_HW04_2026_solutions.md;
  }
];
```

Invalid inputs and the tier each one lands in:

| Input or state                                      | Tier                                               |
| --------------------------------------------------- | -------------------------------------------------- |
| LaTeX-only field on a notebook, or the reverse      | cannot be written (separate submodule types)       |
| Two documents → one package name                    | refused at eval (assertion over the combined list) |
| Notebook `src` not a `.md` file                     | refused at eval (assertion)                        |
| Notebook code raises during execution               | fails the build (jupytext `--execute`)             |
| Template needs a TeX package missing from the slice | fails the notebook build check (Task 4)            |
| Output is a directory, not a file                   | cannot happen (single finalization step)           |

## Reserved seams

None. Every later direction below is cheap to add without a seam.

## Fog (do not build)

- `.ipynb` sources (jupytext reads them, but nothing needs it).
- A configurable engine for notebooks, which would go through the two-stage
  pipeline and needs a spike first.
- Kernels other than Python.
- Automatic TeX package discovery from raw LaTeX inside notebook Markdown.

## Task Breakdown

Tasks 1–5 are tracked in **→ latex-utils#94**; task 6 in **→ garden#3673**.

1. Extract `lib/finalizePdf.nix` from `mkLatexPdfDocument.nix`'s
   install phase. No behaviour change, and the existing tests stay green.
2. Add `notebookType`, `latex-utils.notebooks`, `lib/mkMystPdfDocument.nix`,
   `lib/nbconvertTexPackages.nix` and the template extension.
3. `outputs.nix` and `tex-environment.nix`: combined list, collision and
   `.md` assertions, and the unified env gains the slice when notebooks are
   declared.
4. Tests: nix-unit coverage for the option, the package name, the
   collision and `.md` assertions, and unified-env membership. A `checks`
   entry that **builds** a small fixture notebook containing a figure, a
   `hide-input` cell and a caption-less table, and asserts that `$out` is a
   regular file starting with `%PDF`.
5. Docs: README section, `docs/user/` page, and an `ARCHITECTURE.md` row.
6. Garden migration (a garden PR, after a latex-utils release): bump the
   input, move the four `myst-nb.documents` entries to
   `latex-utils.notebooks`, delete `nix/myst-nb.nix`, slice 3 of
   `nix/texlive-union.nix`, `checks.myst-nb-union-smoke`, and the two
   `\newcounter{none}` lines.

## Supersedes / Dependencies

- depends on: `001-module-level-packages-and-bug-fixes.md` (extraTexPackages
  normalization), `009-documents-aggregate-package.md`
- related: garden#2398 (texlive union), garden#3670 (output-contract fix)
