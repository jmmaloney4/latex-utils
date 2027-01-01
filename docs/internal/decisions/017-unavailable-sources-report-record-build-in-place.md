# ADR 017: A File a Nix Build Cannot See Is Reported, Recorded, or Built in Place

*Date:* 2026-12-16
*Status:* accepted

## Context

A Nix build gets a copy of a document's `src`. The copy holds the tracked tree
and nothing else, and a symlink is copied as the symlink. Two systems keep
file content outside the tracked tree, in two shapes:

- **git-annex** stores a file as a relative symlink into `.git/annex/objects`.
  The copy keeps the link, which then points at nothing.
- **git-lfs** stores a file whose content was not fetched as a pointer: a
  regular file of about 130 bytes of text.

A document with such a figure fails its package build, and the failure reads
as a LaTeX problem. From a consumer (`jmmaloney4/garden`, #3780), a poster with
eight annexed figures:

```
! Package luatex.def Error: File `uwlogocenter.png' not found: using draft setting.
… eight times, on each of three passes
lualatex: Command for 'lualatex' gave return code 1
```

and `output.pdf` is still written, with empty boxes where the figures belong.
For a pointer the engine says something else and stops: `! error:  (file fig.png) (readpng): internal error`, `!  ==> Fatal error occurred, no output PDF file produced!`.

Four facts decide what can be done about it, each measured:

1. **Evaluation cannot tell which files matter.** In the store copy of the
   source, `builtins.readDir` reports the link as `symlink` and
   `builtins.pathExists` returns `true` for it (it uses `lstat`);
   `builtins.readLink` does not exist in Nix 2.35. So "the source holds such a
   file" is all evaluation can know.
2. **Holding such a file does not mean the document needs it.** In garden,
   `elements-of-tropical-geometry` guards its annexed figure with
   `\IfFileExists` and builds; `resume` tracks a symlink into the Nix store
   that nothing reads, and builds. A rule that refuses a source with a
   dangling link breaks documents that build today.
3. **Only the engine knows.** Whether LaTeX read the file is in `output.log`,
   on lines that name the file.
4. **The content is in the checkout.** An annex link resolves in the main
   checkout, where `.git` is a directory, and the link's target names the
   object, so the content can be found from the common git directory of any
   worktree. A pointer names its object by oid. Unlocking files or fetching
   content would put the content in the tree instead, which is a change of
   working-tree state (Consequences).

The consumer's stopgap was a hand-written list of documents to leave out of
its own check (garden#3782). It is a list to forget to update, and it leaves
those documents unchecked.

## Decision

1. **The builder decides after TeX has run.** The default build phase lists
   the files in the source whose content is not in the copy (a symlink that
   does not resolve, a pointer file) and then reads `output.log` for the error
   lines that name one of them. Those are the files LaTeX asked for. The logic
   is in `lib/unavailableSources.sh`, plain shell, so a check can run it on a
   written log.

2. **A document that asked for such a file did not build.** In `"fail"` mode,
   the default, the build fails and its last lines name the files, say why,
   and give the command that builds the document from the working tree. The
   build fails by its own reading of the log, not on latexmk's status alone:
   latexmk does exit nonzero here (12, measured), after `output.pdf` has been
   written with empty boxes, and the status does not say which files.

3. **The flake check records instead of failing or skipping.**
   `mkLatexPdfDocument` takes `unavailableSources = "record"`, which the
   check's build of each document uses. latexmk is run once more, with a
   stand-in in each of the files LaTeX asked for. When that run succeeds, the
   build succeeds and `$out` holds `BLOCKED`, the list of those files. When it
   fails, the build fails: the document has errors the files do not cause, a
   misspelt file name or a broken bibliography. The second run's exit status
   is what decides, not the first run's log, because the log cannot tell: a
   tool that failed, biber on a broken `.bib` for one, writes to its own log
   and leaves no new line in the TeX log. `checks.latex` writes a report
   naming each blocked document and its files.

4. **Every LaTeX document gets an app that builds it in place.**
   `nix run .#<package> -- [<source directory>] [<output PDF>]` copies the
   source to a scratch directory, replaces each annex link by the object its
   target names and each pointer by the object its oid names, and runs the
   same `latexmk`, with the document's own TeX Live environment. It finds the
   source from the checkout when `src` is inside the flake (`_sourceLocation`,
   derived from `self.outPath`): below the top-level directory of the git
   checkout it is run in, which is where the flake is taken to be. A document
   whose source is the flake's own directory, `src = ./.` as in the template,
   is at `.`. It writes `./result-<package>.pdf` by default, names it on its
   last output line, and never writes to the tree. The copy it builds from
   leaves out `.git`, which for a source that is a repository's own directory
   is its object store. The program names every
   tool it runs. Its dates are the store build's: `SOURCE_DATE_EPOCH` defaults
   to 315532800 and `TZ` to UTC, as in a build, and a value the caller set is
   kept. So for a document that reads no file a Nix build cannot see, its
   output is the store build's, byte for byte.

5. **A document cannot take the module's own app name.** It would be
   shadowed in `apps`, as a package name is in `packages`; it is refused when
   the app list is first forced.

6. **Nothing is predicted at evaluation time.** No exclusion list, no scan:
   the first two facts above make any prediction either wrong or blind.

## Alternatives Considered

1. **Store build-read files as plain git objects** (un-annex the figures).
   *Buys:* the smallest change, and hermetic builds everywhere. *Costs:* an
   exception to the consumer's rule that images live in annex (ADR 172 there),
   per file, forever. Rejected by the consumer's owner on 2026-12-16.
2. **Unlock the files in the checkout**, so the tree holds the content and the
   copy gets it. *Buys:* no code here; `nix build` works. *Costs:* a derivation
   then depends on state git does not track (the same revision gives different
   derivations on two machines), with no dirty-tree warning; and in a
   jj-colocated checkout jj snapshots unlocked content as raw bytes into
   commits. Rejected.
3. **Figures as fixed-output inputs, keyed by content.** An annex key carries
   the SHA-256 of the content and a pointer carries its oid, so each figure
   could enter the build as a derivation with that hash: the same derivation
   on every machine, and the content fetched from wherever it is available.
   *Buys:* hermetic builds and a check that covers these documents everywhere,
   CI included. *Costs:* a transport for the content. The consumer's annex
   bucket is private and its objects are reachable only with credentials a
   build must not hold; a public mirror is a decision about personal files; a
   substituter carries it only after some checkout has built it once. Deferred,
   with its trigger in Fog.
4. **Detect at evaluation time and leave such documents out of the check**
   (the consumer's hand-written list, automated). *Costs:* fact 1 makes the
   detection blind to whether the link resolves, and fact 2 makes the rule
   wrong: it drops documents that build. Rejected.
5. **Guard every figure with `\IfFileExists`** and render a placeholder, as one
   consumer document does. *Buys:* a hermetic build. *Costs:* a degraded PDF
   with exit 0, and a burden on every author of every document. Kept as
   something an author may choose, not as the mechanism.
6. **Let `nix build` fall back to the working tree.** A derivation build
   cannot read the working tree in a sandbox, and a result that depends on it
   is not what `nix build` promises. Rejected; hence the separate app.

## Consequences

- **Pros:**
  - The failure of a package build says what happened and what to run. The
    same eight-figure poster now ends with the files, the reason, and
    `nix run .#<package>`.
  - The flake check stays green with such documents and says exactly what it
    did not verify. A document with annexed figures is still checked for every
    error that is not a missing figure, by a second run, which no exclusion
    list gave.
  - The in-place build works from the main checkout and from linked worktrees,
    reads the content without changing the tree, and uses the document's own
    TeX Live environment. For a document that reads no such file its output
    is the store build's byte for byte, and otherwise that plus the figures;
    `checks.build-in-place` compares the two. It names every tool it runs, so
    a shell with no `sed` or `grep` on `PATH` builds too.
- **Cons:**
  - The check is green while a document is unverified beyond "it builds with
    stand-ins". The report is the record; a consumer that needs those
    documents verified where the content is absent needs Alternative 3.
  - The check build of such a document runs TeX twice.
  - The stand-ins are a blank image, a blank page and an empty file. A file
    TeX reads in a way none of them can stand for, an `.eps` say, makes the
    check fail on that document and say so, which is the loud direction.
  - `packages.documents` is unchanged and still fails while any document
    cannot be built from the store copy. A consumer's aggregate stays red
    until Alternative 3, or until those documents are left out by hand.
  - The in-place build is impure by nature: it reads the working tree and the
    repository's object stores, and it needs the content to be there.
  - A document that prints `\today` shows the store build's date, 1 January
    1980, not the day of the run. A caller who wants another date sets
    `SOURCE_DATE_EPOCH`, as for a store build.
  - The error lines the builder matches are the engine's wording, measured on
    lualatex: the missing-file line, `File` followed by the name between a
    backtick and an apostrophe, and the `(file …)` line. An engine that
    reports a file another way makes the check fail on that document, which is
    the loud direction; the e2e checks guard the two shapes measured here.
  - A git-lfs object is looked up only under the common git directory's
    `lfs/objects`, the default; `lfs.storage` and `.lfsconfig` are not read.
  - A custom `buildPhase` or `installPhase` passed to `mkLatexPdfDocument`
    gets none of this; it owns its phases.
  - The list is of the files under the working directory. A document with a
    `workingDirectory` below its source that reads a figure from above it, or
    one whose figure is in an `additionalSources` root, is neither reported
    nor recorded: its package build fails with the engine's error, as before
    this ADR, and its check build fails instead of being recorded. That is
    loud, but the report is where it belongs (latex-utils#118). No consumer
    has the shape yet.
- **Behaviour change:** a package build that read such a file failed before
  with the engine's error and a PDF with empty boxes left in the build
  directory. It fails the same way now, and its last lines say which files
  and what to run.

Invalid states and where each land:

| Input or state                                                                      | Tier                                                                                                              |
| ----------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------- |
| A source with a file whose content is outside the tree                              | allowed; only LaTeX reading it matters                                                                            |
| LaTeX reads such a file, package build                                              | fails, with the files, the reason and `nix run .#<package>`                                                       |
| LaTeX reads such a file, check build                                                | passes when the document builds with stand-ins; `BLOCKED` names the files                                         |
| The engine stopped without a PDF after reading such a file                          | the same: the run with stand-ins decides                                                                          |
| A misspelt figure name in a document that also has annexed ones                     | check fails; a missing-file error for a file whose content is present is a real error                             |
| A blocked document with an error the TeX log does not show, a broken `.bib`         | check fails, and prints what the tool wrote                                                                       |
| The content is not in the checkout, in-place build                                  | fails, and names `git annex get -- <path>` or `git lfs pull --include="<path>"`                                   |
| In-place build with no source directory, outside a checkout or in one that lacks it | exits 64 or 66 before building anything, and says which                                                           |
| In-place build run from an empty environment, with no `PATH`                        | builds; the program names every tool it runs, and borrows none                                                    |
| A document whose source is the flake's own directory, `src = ./.`                   | located at `.`; the program builds from the top of the checkout and names a file to fetch without a leading slash |
| In-place build on a machine in another zone, with another date set                  | the store build's bytes by default (`SOURCE_DATE_EPOCH` 315532800, `TZ` UTC); the caller's values are kept        |
| A document named after the module's own app                                         | cannot be written; refused when the app list is first forced                                                      |
| `unavailableSources` set to anything but `fail` or `record`                         | refused when the builder is evaluated                                                                             |

## Technical Details

```nix
# document-processing.nix
mkDoc = processedDoc: {
  build = mkLatexPdfDocument (processedDoc.doc // { … });
  check = mkLatexPdfDocument (processedDoc.doc // {
    name = "check-${processedDoc.doc.name}";
    unavailableSources = "record";
    …
  });
};
sourceLocation = doc: /* path of `src` below `self.outPath`, or null */;

# outputs.nix
checks.latex = … # builds every `check`; writes and prints `report`
apps.<package> = { type = "app"; program = "${build.buildInPlace}/bin/<package>"; };
```

The error lines, as the engine wrote them on the fixtures:

| Source          | Error lines in `output.log`                                                      | `output.pdf` |
| --------------- | -------------------------------------------------------------------------------- | ------------ |
| annex link      | `` ! Package luatex.def Error: File `fig.png' not found: using draft setting. `` | written      |
| git-lfs pointer | `! error:  (file fig.png) (readpng): internal error`                             | none         |
|                 | `!  ==> Fatal error occurred, no output PDF file produced!`                      |              |

On the consumer's poster, inside the kept failed build: 8 files unavailable,
8 asked for.

Why the check decides by a second run and not by the first run's log, measured
with latexmk 4.87 and lualatex on TeX Live 2025 (garden's environment):

| Document                                   | First run                      | With a stand-in in the figure's place |
| ------------------------------------------ | ------------------------------ | ------------------------------------- |
| nothing wrong                              | exit 0                         |                                       |
| figure missing only                        | exit 12, one `!` line          | exit 0                                |
| figure missing, sound bibliography         | exit 12, one `!` line          | exit 0                                |
| figure missing, `.bib` with a syntax error | exit 12, the same one `!` line | exit 12, no `!` line                  |
| `.pdf` figure missing                      | exit 12                        | exit 0                                |
| `\input` file missing                      | exit 12, emergency stop        | exit 0                                |

The first run cannot tell the third row from the fourth. In the fourth, bibtex
and biber write their error to `.blg` and latexmk exits nonzero with nothing
new in `output.log`. Reading `! ` lines, the check therefore recorded a
document with a broken bibliography as blocked and passed it (latex-utils#117
review, second round; confirmed with the second run's verdict ignored). An
image stand-in serves every image name: TeX tells an image by its content, so a
blank PNG loads as `photo.jpg` and as `diag.pdf`.

Seven things the checks caught that reading the code had not:

- `find -size -1k` rounds up to whole KiB and so matches only empty files; a
  pointer is about 130 bytes. The bound is in bytes (`-4096c`).
- A stdenv build runs with `pipefail`, so the pointer search's `grep` exiting
  1 on a source with no pointer ended the build inside the helper. "No match"
  is the ordinary case and is not an error.
- `grep -l` ends names with a newline; a loop that reads NUL-delimited names
  never entered its body, so pointers were never replaced.
- A document named after the module's own app was refused when `packages` was
  forced, and not when `apps` was: the app list was built from the unchecked
  list of documents, so the module's own app shadowed the document's without
  a word. The app list is built from the checked one, and a nix-unit test
  forces `apps` alone.
- The report looked for each document's PDF under the document's name, while
  the check build installs it under its own, and a bare `test` under `set -e`
  ended the build without a word. Every fixture with the check on held one
  blocked document, so a document that built never reached that line; the
  first consumer to turn the check on did. A fixture with one entry of each
  outcome is built by `checks.flake-check`, and each failure in the report
  says what it found.
- The in-place program borrowed `sed` and `grep` from the caller's `PATH`
  (latex-utils#117 review, third round). `nix run` leaves the default
  directories on `PATH`, and on a NixOS container they hold neither: the
  pointer search found nothing, the pointer stayed a pointer, and the build
  failed with the engine's error instead of naming the fetch command. The
  check had not seen it because a build environment has both. Every run in
  the check now starts from an empty environment (`env -i`). Measured with
  the check changed and the program not: `find: 'grep': No such file or directory`, then `libpng error: Not a PNG file`; with `gnused` and
  `gnugrep` on the program's own `PATH`: passes.
- Defaulting `SOURCE_DATE_EPOCH` made two in-place runs agree and still left
  the PDF different from the store build's. The comparison in
  `checks.build-in-place` showed why: the same instant, written
  `D:19791231180000-06'00'` in the machine's zone where the store build has
  `D:19800101000000Z`. A build's clock is UTC, so `TZ` is defaulted to UTC.

The review of latex-utils#117 found two more, which the checks had not because
no fixture had its source at the flake's root: `sourceLocation` gave `null` for
`src = ./.`, the template's shape, so the program asked for a source directory
and said it was not inside the flake; and from the root a file to fetch was
named `/fig.png`. A fixture with that shape covers both.

Its next pass found what building that shape had made possible: the copy of
the source took `.git` with it, which for a source that is a repository's own
directory is its object store. The copy now leaves `.git` out, and the check
plants a file there that cannot be read, so a copy that takes it fails. The
same pass found the limit in Consequences, which is latex-utils#118.

## Reserved seams

None.

## Fog (do not build)

- **Figures as content-addressed inputs** (Alternative 3). Build it when a
  consumer needs annex-sourced documents verified or published where the
  content is absent: a CI gate that runs from a bare clone, or a site that
  consumes `packages.<name>`. The decision it needs first is the transport,
  and each candidate is a decision for the consumer's owner: a substituter
  (works only after a first build somewhere), a read-only mirror of build-read
  content (a statement about which files may be public), or credentials in a
  build. No seam is needed: it replaces how the builder assembles its copy of
  `src`.
- git-lfs storage configuration other than the default (`lfs.storage`,
  `.lfsconfig`), when a consumer has one.
- Reading the error lines of engines other than lualatex, when a consumer
  builds such a document with one.

## Task Breakdown

One PR in this repository, tracked in **→ latex-utils#116**: the builder
change, the app, the check, six checks and a nix-unit suite, this ADR, the
README and `ARCHITECTURE.md`. Consumer follow-up, in `jmmaloney4/garden`: bump
the pin, turn on `flakeCheck`, delete the hand-written exclusion list, and
close garden#3780 with the rule for authors. Open here: **→ latex-utils#118**,
a file above the working directory or in an `additionalSources` root.

## Supersedes / Dependencies

- depends on: `014-lazy-source-scanning-and-sandbox-tests.md` and
  `016-one-package-set-per-document.md` (`mkDoc` takes the processed record)
- related: `jmmaloney4/garden` ADR 172 (git-annex migration), whose rule this
  keeps and works around
