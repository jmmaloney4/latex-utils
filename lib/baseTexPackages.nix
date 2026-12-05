/*
The TeX Live toolchain every latex-utils environment shares, on top of
`scheme-basic`: the per-document LaTeX env, the per-notebook env and the unified
env. Returns an attrset of derivations (not a list) so callers can merge with
`//` and let the rightmost source win for overlapping keys.
*/
{pkgs}: {
  inherit
    (pkgs.texlive)
    latex-bin
    latexmk
    biblatex
    biber
    csquotes
    luaotfload
    fontspec
    lm
    cm
    ec
    tex-gyre
    ;
}
