# End-to-end check for what "record" mode refuses (ADR 017). A document that
# reads a file a Nix build cannot see, and also has an error of its own, must
# fail the flake check.
#
# The error is one the first run's TeX log cannot show. biber fails on the
# broken .bib, writes that to its own .blg, and latexmk exits nonzero with no
# further "! " line: the first run reads exactly like the same document with a
# sound bibliography, which the check flake-check records as blocked. So the
# first run's log cannot tell the two apart. The second run, with a stand-in in
# the figure's place, can: measured, it exits 0 for the one and nonzero for the
# other.
#
# `testBuildFailure'` builds only when this build fails, with exit code 1 and
# that message in its log.
{
  pkgs,
  check,
}:
pkgs.testers.testBuildFailure' {
  drv = check;
  expectedBuilderLogEntries = [
    "with a stand-in in place of each of those files the build still fails"
  ];
}
