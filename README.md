# latex-utils: Reproducible LaTeX Document Packaging with Nix Flakes

**latex-utils** builds LaTeX documents as Nix packages.

______________________________________________________________________

## Table of Contents

- [Features](#features)
- [Quickstart](#quickstart)
- [Composable Development Environments](#composable-development-environments)
- [Automatic Package Discovery](#automatic-package-discovery)
- [Module-Level Extra Packages](#module-level-extra-packages)
- [Executed MyST Notebooks](#executed-myst-notebooks)
- [Usage Details](#usage-details)
- [Unified TeX Live Environment for IDE Integration](#unified-tex-live-environment-for-ide-integration)
- [Font Loading and Fontconfig Caching](#font-loading-and-fontconfig-caching)
- [Library Functions](#library-functions)
- [Full flake.nix Example](#example-full-flakenix)
- [Documentation](#documentation)

______________________________________________________________________

## Features

- Build multiple LaTeX documents from one configuration.
- Reproducible output across machines.
- Scans `\usepackage{...}` commands and includes required TeX Live packages.
- `% CTAN:` comments map package names when CTAN and nixpkgs names differ.
- Shared package lists with module-level packages.
- Minimal boilerplate for flake-parts modules.
- Create a unified TeX Live environment for IDEs.
- VSCode integration via settings fragments.
- Shell fragments compose with other environments.
- Configurable default latexmk engine shared by the dev shell wrapper and VS Code recipes.

______________________________________________________________________

## Quickstart

1. **Add latex-utils to your flake**

   ```nix
   inputs.latex-utils.url = "github:jmmaloney4/latex-utils";
   inputs.flake-parts.url = "github:hercules-ci/flake-parts";
   ```

2. **Import the module and declare your documents**

   ```nix
   # In your flake.nix
   outputs = { self, flake-parts, latex-utils, nixpkgs }@inputs:
     flake-parts.lib.mkFlake { inherit self inputs; } {
       systems = [ "x86_64-linux" ];
       imports = [
         inputs.latex-utils.modules.flake.latex-utils
       ];

       latex-utils.documents = [
         {
           name = "paper.pdf";
           src = ./.;
           # inputFile = "main.tex";
           # extraTexPackages = [];
         }
         {
           name = "slides.pdf";
           src = ./slides;
           inputFile = "slides.tex";
         }
       ];

       perSystem = { config, pkgs, system, ... }: {
         # One-liner: use the ready-made dev shell
         devShells.default = config.devShells.latex-utils;
       };
     };
   ```

3. **Build your PDFs**

   ```sh
   nix build .#paper
   nix build .#slides
   nix build .#default
   ```

4. **Enter the development environment**

   ```sh
   nix develop
   nix develop .#latex-utils
   ```

   latex-utils scans your `.tex` files for packages and adds them automatically. The development shell includes LaTeX Workshop and LTeX-LS configuration.

______________________________________________________________________

## Composable Development Environments

latex-utils supplies shell fragments to create custom development environments.

### Available Shell Components

| Component         | Access Path                          | Description                              |
| ----------------- | ------------------------------------ | ---------------------------------------- |
| Unified TeX Shell | `config.latex-utils.unifiedTexShell` | TeX Live with packages, latexmk, ltex-ls |
| VSCode Shell      | `config.latex-utils.vscodeShell`     | Unified TeX shell plus VSCode settings   |
| Complete DevShell | `config.devShells.latex-utils`       | Ready-to-use shell (uses VSCode shell)   |

### Usage Patterns

- Prefer a single fragment. `config.latex-utils.vscodeShell` already includes the unified TeX environment. Composing both fragments just duplicates shellHook messages.

Use the complete dev shell:

```nix
{
  latex-utils.documents = [ /* ... */ ];

  perSystem = { config, ... }: {
    devShells.default = config.devShells.latex-utils;
  };
}
```

Compose your own shell without VSCode integration:

```nix
{
  latex-utils.documents = [ /* ... */ ];
  latex-utils.enableVSCode = false;

  perSystem = { config, pkgs, ... }: {
    devShells.my-latex = pkgs.mkShell {
      inputsFrom = [ config.latex-utils.unifiedTexShell ];
      buildInputs = [ pkgs.git pkgs.my-custom-tool ];
      shellHook = ''
        echo "Custom LaTeX environment ready!"
      '';
    };
  };
}
```

Extend the VSCode shell:

```nix
{
  latex-utils.documents = [ /* ... */ ];

  perSystem = { config, pkgs, ... }: {
    devShells.extended-latex = pkgs.mkShell {
      inputsFrom = [ config.latex-utils.vscodeShell ];
      buildInputs = [
        pkgs.pandoc
        pkgs.imagemagick
        pkgs.inkscape
      ];
    };
  };
}
```

### Configuration Options

| Option                                | Type               | Default      | Description                                                   |
| ------------------------------------- | ------------------ | ------------ | ------------------------------------------------------------- |
| `latex-utils.enableVSCode`            | `bool`             | `true`       | Enable VSCode integration in dev shells                       |
| `latex-utils.documents`               | `list`             | `[]`         | Documents to build                                            |
| `latex-utils.extraTexPackages`        | `list` or function | `[]`         | Additional packages for all documents                         |
| `latex-utils.commonAdditionalSources` | `list of paths`    | `[]`         | Shared source roots added to all documents' LaTeX search path |
| `latex-utils.latexmk.engine`          | `enum`             | `"lualatex"` | Default engine: `lualatex`/`xelatex`/`pdflatex`               |

Shell fragments can be accessed from flake outputs:

```sh
nix develop github:jmmaloney4/latex-utils#latex-utils.x86_64-linux.unifiedTexShell
nix develop github:jmmaloney4/latex-utils#latex-utils.x86_64-linux.vscodeShell
```

______________________________________________________________________

## Avoiding TeX Live Environment Conflicts

When shells include tools that provide their own TeX Live installations (for example, treefmt with latexindent), PATH conflicts can occur.

### Solution

Configure treefmt to use a latexindent wrapper that points to the unified environment:

```nix
{
  latex-utils.documents = [ /* ... */ ];

  perSystem = { config, pkgs, lib, self', ... }: {
    treefmt.config = {
      inherit (config.flake-root) projectRootFile;
      package = pkgs.treefmt;
      programs.alejandra.enable = true;
      programs.latexindent = {
        enable = true;
        package = self'.packages.latexindent;
      };
    };

    devShells.default = pkgs.mkShell {
      inputsFrom = [ config.latex-utils.vscodeShell ];
      buildInputs = [
        config.treefmt.build.wrapper
        # additional tools
      ];
    };
  };
}
```

Key points

- `self'.packages.texlive` contains all discovered packages.
- `lib.getExe' self'.packages.texlive "latexindent"` extracts the binary path.
- Use `config.devShells.latex-utils` or `config.latex-utils.vscodeShell` instead of composing both fragments.

______________________________________________________________________

## Automatic Package Discovery

latex-utils scans your sources to find required packages.

1. Recursively searches `.tex` and `.cls` files.
2. Reads `\usepackage{...}` commands to determine package names.
3. Adds the corresponding packages.
4. Combines them with any `extraTexPackages`.

### Supported Formats

```latex
% Single package
\usepackage{amsmath}

% Multiple packages
\usepackage{amsmath, amssymb, amsthm}

% Packages with options
\usepackage[utf8]{inputenc}
\usepackage[margin=1in]{geometry}

% Complex options
\usepackage[backend=biber, style=alphabetic]{biblatex}
```

### CTAN Package Name Mapping

```latex
\usepackage{tikz}      % CTAN: pgf
\usepackage{beamer}    % CTAN: beamer
\usepackage{algorithm} % CTAN: algorithms
\usepackage{somepackage} % CTAN: ctanpkg1, ctanpkg2
```

### Manual Package Override

```nix
latex-utils.documents = [
  {
    name = "mydoc.pdf";
    src = ./.;
    extraTexPackages = [
      "mathrsfs"
      "xcolor"
    ];
  }
];
```

### Note on `mathrsfs` Package

Minimal TeX Live schemes may omit packages required for `\usepackage{mathrsfs}`. Include both `jknapltx` and `rsfs`:

```latex
\usepackage{mathrsfs} % CTAN: jknapltx, rsfs
```

or in the Nix configuration:

```nix
latex-utils.extraTexPackages = [ "jknapltx" "rsfs" ];
```

Larger TeX Live schemes generally include them.

### Example: Complex Document Structure

```latex
% main.tex
\documentclass{article}
\usepackage{amsmath, amssymb}
\usepackage{tikz}           % CTAN: pgf
\usepackage[backend=biber]{biblatex}
\input{chapters/intro}
\begin{document}
% ...
\end{document}

% chapters/intro.tex
\usepackage{algorithm}      % CTAN: algorithms
\usepackage{listings}
```

latex-utils detects `amsmath`, `amssymb`, `pgf`, `biblatex`, `algorithms`, and `listings`.

```nix
latex-utils.documents = [
  {
    name = "paper.pdf";
    src = ./.;
  }
];
```

______________________________________________________________________

## Module-Level Extra Packages

Specify TeX Live packages once for all documents.

```nix
{
  latex-utils.extraTexPackages = [
    "amsmath"
    "amssymb"
    "mathtools"
    "geometry"
    "fancyhdr"
  ];

  latex-utils.documents = [
    {
      name = "paper1.pdf";
      src = ./paper1;
      extraTexPackages = [ "tikz" ];
    }
    {
      name = "paper2.pdf";
      src = ./paper2;
    }
  ];
}
```

### Advanced Usage with Functions

```nix
{
  latex-utils.extraTexPackages = [
    pkgs.texlive.amsmath
    pkgs.texlive.unicode-math
    myCustomTexPackage
  ];

  latex-utils.extraTexPackages = discovered: [
    "amsmath"
    "amssymb"
  ] ++ lib.optionals (pkgs.stdenv.hostPlatform.isDarwin) [
    "darwin-specific-package"
  ];
}
```

Benefits

1. Avoids repeating common packages.
2. Keeps documents consistent.
3. Documents can still specify their own packages.
4. Works even without specific documents.

Common use cases include group templates, course materials, and large projects.

### Precedence Rules

- Document-level packages override module-level packages if necessary.
- The unified environment includes all packages from all levels.

______________________________________________________________________

## Executed MyST Notebooks

A MyST notebook (`.md` with `{code-cell}` fences) can be a document too. Its code
runs at build time, so figures and numbers come from the code:

```nix
latex-utils.notebooks = [
  {
    name = "homework-solutions.pdf";
    src = ./homework-solutions.md;
    pythonPackages = ps: [ps.numpy ps.sympy ps.matplotlib];
    # hideInputTags = ["hide-input"];  # cells whose source is dropped from the PDF
  }
];
```

`nix build .#homework-solutions` gives the PDF file itself. Notebooks share the
package namespace, the `documents` aggregate and the `default` package with LaTeX
documents (LaTeX first), and two entries with the same package name are refused at
evaluation time. latex-utils supplies the TeX Live packages nbconvert needs and an
nbconvert template that fixes caption-less tables. See
[docs/user/notebooks.md](docs/user/notebooks.md).

______________________________________________________________________

## Usage Details

- Each entry in `latex-utils.documents` becomes a Nix package.
- The package name is `name` without `.pdf`.
- `packages.default` is the first document listed.

### Document Options

| Option              | Type               | Default    | Description                                                   |
| ------------------- | ------------------ | ---------- | ------------------------------------------------------------- |
| `name`              | `string`           | required   | PDF and package name                                          |
| `src`               | `path`             | required   | Source directory                                              |
| `workingDirectory`  | `string`           | `.`        | Build directory within `src`                                  |
| `inputFile`         | `string`           | `main.tex` | Main `.tex` file                                              |
| `additionalSources` | `list of paths`    | `[]`       | Extra source roots added to this document's LaTeX search path |
| `extraTexPackages`  | `list` or function | `[]`       | Additional packages                                           |

### Figures that git-annex or git-lfs stores

A Nix build gets a copy of the tracked tree, and git keeps the content of
some files outside it: git-annex stores a file as a symlink into `.git`, and
git-lfs stores a file whose content was not fetched as a pointer. LaTeX
cannot read those from the copy. latex-utils neither moves the content nor
changes your checkout:

- `nix build .#<package>` fails, and its last lines name the files and give
  the command below. A PDF with empty boxes is not treated as a build.
- `nix run .#<package> -- [<source directory>] [<output PDF>]` builds the same
  document from the working tree, reading the content from the repository. It
  finds the source in the checkout when `src` is inside the flake (including
  `src = ./.`), and writes `./result-<package>.pdf`. Nothing in the tree is
  written, and nothing is needed from your `PATH`. Its dates are the Nix
  build's; set `SOURCE_DATE_EPOCH` for another.
- `nix flake check` (with `latex-utils.flakeCheck = true`) builds every
  document. One that reads such a file passes and is named in the check's
  report with the files; any other error in it still fails the check.

A figure LaTeX does not read, one guarded with `\IfFileExists` for instance,
does not count. When the content is not in your checkout, the in-place build
names the command that fetches it. The files listed are those under the
document's `workingDirectory`: a figure read from above it, or from an
`additionalSources` root, is not reported yet ([#118](https://github.com/jmmaloney4/latex-utils/issues/118)).
See
[ADR 017](docs/internal/decisions/017-unavailable-sources-report-record-build-in-place.md).

### Shared templates and composable source paths

Use `latex-utils.commonAdditionalSources` to make repository-wide LaTeX assets
available to every document, or `additionalSources` for per-document shared
inputs.

```nix
latex-utils.commonAdditionalSources = [ ./templates ];

latex-utils.documents = [
  {
    name = "2026-02-01_agreement-a-jack-maloney.pdf";
    src = ./executed/2026-02-01_agreement-a/latex;
    workingDirectory = "generated/jack-maloney";
    inputFile = "main.tex";
  }
  {
    name = "2026-01-15_agreement-b-john-smith.pdf";
    src = ./executed/2026-01-15_agreement-b/latex;
    workingDirectory = "generated/john-smith";
    inputFile = "main.tex";
    additionalSources = [ ./agreement-b-assets ];
  }
];
```

Each root is copied into the Nix store and becomes a dependency of the
document's build, so it is visible inside the sandbox even when it sits outside
the document's `src`. At build time each root goes on `TEXINPUTS`, `BIBINPUTS`
and `BSTINPUTS` as `root//`, so kpathsea searches it and every directory below
it. `\documentclass{cavinslegal}` then resolves `templates/cavinslegal.cls`,
and bibtex or biber resolve a shared `.bib` in any subdirectory, without copying
either into each document directory. The roots are also scanned for package
discovery. A root must be a Nix path (`./templates`) or a derivation. A plain
string such as `"/home/me/templates"` is refused at evaluation, because a
sandboxed build could not see it. Package discovery reads a derivation root at
evaluation time, which is import-from-derivation, just as for a derivation
`src`. Prefer path roots where `allow-import-from-derivation` is off.

Document-specific `additionalSources` are searched before
`commonAdditionalSources`, so a document can override a shared class, style, or
bibliography when needed.

### Enhanced extraTexPackages Support

```nix
latex-utils.documents = [
  {
    name = "mydoc.pdf";
    src = ./.;
    extraTexPackages = [ "mathrsfs" "xcolor" ];
  }
];
```

```nix
latex-utils.documents = [
  {
    name = "mydoc.pdf";
    src = ./.;
    extraTexPackages = [
      pkgs.texlive.mathrsfs
      pkgs.texlive.xcolor
      myCustomTexPackage
    ];
  }
];
```

```nix
latex-utils.documents = [
  {
    name = "mydoc.pdf";
    src = ./.;
    extraTexPackages = [
      "mathrsfs"
      pkgs.texlive.xcolor
      myCustomTexPackage
    ];
  }
];
```

```nix
latex-utils.documents = [
  {
    name = "mydoc.pdf";
    src = ./.;
    extraTexPackages = discovered:
      if builtins.hasAttr "tikz" discovered
      then [ "pgfplots" "pgfplotstable" ]
      else [ "standalone" ];
  }
];
```

```nix
latex-utils.documents = [
  {
    name = "mydoc.pdf";
    src = ./.;
    extraTexPackages = discovered: [
      "xcolor"
      pkgs.texlive.mathrsfs
    ] ++ (
      if builtins.hasAttr "amsmath" discovered
      then [ pkgs.texlive.amssymb pkgs.texlive.amsthm ]
      else []
    );
  }
];
```

Functions receive discovered packages as derivations and return a list of strings or derivations. This allows conditional package inclusion.

______________________________________________________________________

## Unified TeX Live Environment for IDE Integration

latex-utils builds a TeX Live environment that contains all required packages.

- `config.latex-utils.unifiedTexShell` provides the environment.
- `config.latex-utils.vscodeShell` adds VSCode integration.
- `config.devShells.latex-utils` is the complete shell.

### Quick Setup

```nix
devShells.default = config.devShells.latex-utils;
```

### Engine and Recipes

- Set default engine (for CLI, VS Code, and recipes):

```nix
latex-utils.latexmk.engine = "xelatex"; # or "lualatex", "pdflatex"
```

- Generated outputs:

  - `packages.latexmk` → wrapper script that injects shared defaults (engine, outDir, synctex, bibtex)
  - `packages.vscodeSettings` → VS Code settings JSON with LaTeX Workshop recipes/tools wired to the wrapper

- When you enter the dev shell we set `LATEXMK_OPTS` to the same defaults, so CLI and `direnv` workflows match VS Code out of the box.

### Disabling VS Code Integration

```nix
latex-utils.enableVSCode = false;
```

### Using the Composable Fragments

```nix
devShells.myCustomShell = pkgs.mkShell {
  inputsFrom = [
    config.latex-utils.vscodeShell
  ];
  buildInputs = [ pkgs.pandoc ];
};
```

Use only `unifiedTexShell` for a TeX environment without VS Code.

______________________________________________________________________

## Font Loading and Fontconfig Caching

latex-utils prebuilds a fontconfig cache containing all fonts from your TeX environment. This cache is reused to avoid rebuilding it for each document. Updates to the font set trigger a cache rebuild.

______________________________________________________________________

## Example: Full flake.nix

```nix
{
  description = "A sample LaTeX project using latex-utils";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    latex-utils.url = "github:jmmaloney4/latex-utils";
    git-hooks-nix.url = "github:cachix/git-hooks.nix";
    treefmt-nix.url = "github:numtide/treefmt-nix";
  };

  outputs = { self, flake-parts, latex-utils, nixpkgs, ... }@inputs:
    flake-parts.lib.mkFlake { inherit self inputs; } {
      systems = [ "x86_64-linux" ];

      imports = [
        inputs.latex-utils.modules.flake.latex-utils
        # inputs.git-hooks-nix.flakeModule
        # inputs.treefmt-nix.flakeModule
      ];

      latex-utils.extraTexPackages = [
        "amsmath"
        "geometry"
        "hyperref"
      ];

      latex-utils.latexmk.engine = "lualatex"; # default

      latex-utils.documents = [
        {
          name = "thesis.pdf";
          src = ./.;
        }
        {
          name = "poster.pdf";
          src = ./poster;
          inputFile = "poster.tex";
          extraTexPackages = [ "tikzposter" "tikz" ];
        }
      ];

      perSystem = { config, pkgs, system, lib, ... }: {
        devShells.default = config.devShells.latex-utils;
      };
    };
}
```

______________________________________________________________________

## Library Functions

Utility functions are available under `lib/`.

______________________________________________________________________

## Documentation

Documentation is in `docs/` and uses [mkdocs](https://www.mkdocs.org/).

Build the docs:

```bash
nix build .#documentation
```

Live preview:

```bash
nix run .#watch-documentation
```

______________________________________________________________________
