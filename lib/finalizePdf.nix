/*
Function: finalizePdf

Description:
  The single place that defines what a document package's `$out` is: one
  regular PDF file with a content-derived, reproducible trailer /ID. Every
  builder (LaTeX and notebook) ends its install phase with this script, so
  the output contract cannot drift between kinds of document.

Parameters (attribute set):
  input (string, required): path of the finished PDF in the build directory,
                            as a shell word (for example "output.pdf").
  output (string, optional, default "$out"): where the finished PDF goes: a
                            variable or a path, which the script puts in
                            double quotes, so it may contain spaces. A
                            builder whose `$out` is a directory names the
                            file inside it.

Returns:
  attrset with
    nativeBuildInputs: tools the script needs (qpdf, jq); add them to the
                       derivation.
    script: shell text for an install phase. Rewrites `input` and moves the
            result to `output`, so by default `$out` is the PDF file itself,
            not a directory.
*/
{pkgs}: {
  nativeBuildInputs = [pkgs.qpdf pkgs.jq];

  script = {
    input,
    output ? "$out",
  }: ''
    # The engine bakes build entropy (wall clock + file metadata) into the
    # trailer /ID, which is the only byte-level difference between two
    # otherwise identical builds (#58). Dates are already pinned (stdenv
    # exports SOURCE_DATE_EPOCH=315532800 and the texlive wrapper honours
    # it), so SOURCE_DATE_EPOCH alone does not help.
    #
    # `qpdf --deterministic-id` alone is NOT enough: when the input already
    # has an /ID, qpdf keeps its first element and only regenerates the
    # second. So round-trip through qpdf's lossless JSON form with the
    # trailer /ID removed; qpdf then writes a fresh /ID with both elements
    # derived from the file contents (not --static-id, which would give
    # every document the same ID). Engine-agnostic.
    # qpdf exits 3 for warnings but still writes a usable file.
    rc=0
    qpdf --json --json-output --json-stream-data=inline \
      ${input} finalize.json || rc=$?
    if [ "$rc" -ne 0 ] && [ "$rc" -ne 3 ]; then
      echo "qpdf failed to export the PDF to JSON (exit $rc)" >&2
      exit "$rc"
    fi
    jq -c 'del(.qpdf[1].trailer.value["/ID"])' finalize.json > finalize.noid.json
    rc=0
    qpdf --deterministic-id --json-input finalize.noid.json \
      finalize.deterministic.pdf || rc=$?
    if [ "$rc" -ne 0 ] && [ "$rc" -ne 3 ]; then
      echo "qpdf failed to rebuild the PDF with a deterministic /ID (exit $rc)" >&2
      exit "$rc"
    fi
    mv finalize.deterministic.pdf "${output}"
  '';
}
