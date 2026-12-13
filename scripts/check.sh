#!/usr/bin/env bash
# Everything that needs no S3 server (scripts/live-test.sh has the rest):
#
#  1. okkama fmt --check, okkama check and okkama lint on every source;
#  2. the unit tests: `okkama run -t` on the package's modules and on
#     tests/s3.ok (the client through a scripted server, AWS's S3 examples)
#     and tests/sigv4_vectors.ok (AWS's SigV4 suite);
#  3. the README's quickstart is examples/quickstart.ok, byte for byte, and
#     its output block is examples/quickstart.expected;
#  4. a clean external Blade project with a copy of this repository as its
#     dependency: blade sync and blade build of the quickstart (it is run
#     against a server by scripts/live-test.sh).
#
# Needs okkama and blade (0.7.5) on PATH, rsync and python3. Run it from
# anywhere; it works in the repository root.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
cd "$here"
status=0
step() { echo "== $*"; }

step "format"
okkama fmt --check src/*.ok tests/*.ok examples/*.ok || status=1

step "check and lint (package and suites)"
for f in src/*.ok tests/*.ok; do
    okkama check "$f" || status=1
    okkama lint "$f" || status=1
done

step "unit tests"
for f in src/*.ok tests/s3.ok tests/sigv4_vectors.ok; do
    echo "-- okkama run -t $f"
    okkama run -t "$f" || status=1
done

step "README quickstart is examples/quickstart.ok"
python3 -I - "$here" <<'PY' || status=1
import re, sys, pathlib
root = pathlib.Path(sys.argv[1])
readme = (root / "README.md").read_text(encoding="utf-8")
m = re.search(r"<!-- quickstart:begin -->\n```typescript\n(.*?)```\n<!-- quickstart:end -->", readme, re.S)
if not m:
    sys.exit("README.md has no quickstart block between the markers")
if m.group(1) != (root / "examples/quickstart.ok").read_text(encoding="utf-8"):
    sys.exit("README.md quickstart differs from examples/quickstart.ok")
m = re.search(r"<!-- output:begin -->\n```text\n(.*?)```\n<!-- output:end -->", readme, re.S)
if not m or m.group(1) != (root / "examples/quickstart.expected").read_text(encoding="utf-8"):
    sys.exit("README.md quickstart output differs from examples/quickstart.expected")
print("README quickstart and its output match the examples")
PY

step "clean Blade project: quickstart (sync, lint, build)"
app="$("$here/scripts/blade-project.sh" "$here/.test/quickstart" examples/quickstart.ok)"
(cd "$app" && okkama lint src/main.ok && blade build) || status=1

[[ $status == 0 ]] && echo "all checks passed" || echo "CHECKS FAILED" >&2
exit $status
