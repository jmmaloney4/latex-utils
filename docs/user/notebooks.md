# Executed MyST Notebooks

latex-utils can build a **MyST notebook** into a PDF. The notebook's
`{code-cell}` fences are executed during the build, so figures and computed
numbers come from the code and not from hand-copied values. A notebook is a
second kind of document: it becomes a flake package whose output is a PDF file,
exactly like a LaTeX document.

Design record: `docs/internal/decisions/015-executed-myst-notebooks-as-documents.md`.

## Declaring a notebook

```nix
{
  imports = [inputs.latex-utils.flakeModule];

  latex-utils.notebooks = [
    {
      name = "homework-solutions.pdf";
      src = ./homework-solutions.md;
      pythonPackages = ps: [ps.numpy ps.sympy ps.matplotlib];
    }
  ];
}
```

`nix build .#homework-solutions` produces `result`, which is the PDF file
itself (`nix build .#x && open result` opens the PDF, not a folder).

| Option             | Default                                           | Meaning                                                                                                                             |
| ------------------ | ------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------- |
| `name`             | required                                          | Output PDF name. `.pdf` is optional; the package attribute is the name without `.pdf`.                                              |
| `src`              | required                                          | One MyST `.md` file. Anything else is refused at evaluation time.                                                                   |
| `pythonPackages`   | `ps: [ps.numpy ps.scipy ps.matplotlib ps.pandas]` | Libraries the notebook imports, from `pkgs.python3Packages`. jupytext, nbconvert, ipykernel and matplotlib-inline are always added. |
| `hideInputTags`    | `["hide-input"]`                                  | Cell tags whose source is dropped from the PDF while their output is kept.                                                          |
| `extraTexPackages` | `[]`                                              | Extra TeX Live packages; same formats as for documents, merged with the module-level list (the notebook's own entries win).         |

A notebook cannot carry `inputFile` or `workingDirectory`, and a LaTeX document
cannot carry `pythonPackages`: they are separate option types.

## The notebook file

A MyST notebook is Markdown with a YAML header naming a kernel, and code in
`{code-cell}` fences:

````markdown
---
title: "My notebook"
jupytext:
  formats: md:myst
kernelspec:
  display_name: Python 3
  language: python
  name: python3
---

# Results

```{code-cell} ipython3
:tags: [hide-input]
import numpy as np
x = np.linspace(0, 1, 5)
```

```{code-cell} ipython3
print(x.sum())
```
````

The first cell is tagged `hide-input`: its output stays in the PDF and its
source does not.

## Packages and outputs

Notebooks and LaTeX documents share one package namespace and one output
contract:

- `packages.<name>`: the PDF file, with a deterministic trailer `/ID`.
- `packages.documents`: the aggregate copies every notebook to
  `$out/<name>.pdf`, and every LaTeX document under its declared `name`
  (unchanged from before notebooks existed).
- `packages.default`: the first of `documents ++ notebooks`, so LaTeX documents
  keep their `default` when notebooks are added.

Two entries of any kind that map to the same package name are refused at
evaluation time with a message naming both. This is also true for two LaTeX
documents, which used to silently keep the last one. So is a document of
either kind named after a package latex-utils defines itself (`texlive`,
`latexmk`, `latexindent`, `documents`, `default`, …), which used to be
silently shadowed.

## TeX Live for notebooks

nbconvert's LaTeX template loads packages beyond `scheme-basic`, and its PDF
exporter runs `xelatex` by name. latex-utils owns that list
(`lib/nbconvertTexPackages.nix`), so you do not.

- Each notebook builds in its own env: `scheme-basic`, the latex-utils base
  set, the nbconvert slice, and your `extraTexPackages` (which win on overlap).
- The engine is always `xelatex`. It does not follow `latex-utils.latexmk.engine`,
  which configures latexmk for LaTeX documents and the dev shell.
- The unified env (`packages.texlive`, the dev shells) gains the nbconvert slice
  only when at least one notebook is declared.

latex-utils ships a thin nbconvert template (`lib/nbconvert-template/latex-utils`)
that extends nbconvert's `latex` template. It defines the `none` counter that
pandoc's LaTeX writer needs for a table with no caption, so notebooks no longer
need `\newcounter{none}`. Remove it from any notebook that has it: a second
definition fails the build with `Command \c@none already defined`.

## Without flake-parts

```nix
let
  latexUtilsLib = import "${inputs.latex-utils}/lib" {inherit pkgs;};
in
  latexUtilsLib.mkMystPdfDocument {
    name = "homework-solutions";
    src = ./homework-solutions.md;
  }
```

See `docs/user/library.md` for the argument list.

## Limits

- The build executes the notebook's code in the Nix sandbox: a notebook that
  fetches from the network fails, by design.
- Only `.md` sources and the Python kernel are supported.
- The engine for notebooks is not configurable.
