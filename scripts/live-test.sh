#!/usr/bin/env bash
# The live tests: starts an S3-compatible server in Docker
# (scripts/s3-server.sh), runs tests/live.ok against it, then runs the
# README's quickstart in a clean external Blade project (blade sync, build,
# run) and compares its output with examples/quickstart.expected. The server
# is stopped at the end, whatever happened.
#
#     scripts/live-test.sh            # MinIO, then the Versity S3 Gateway
#     scripts/live-test.sh minio      # one of them
#
# Needs Docker, curl, rsync, and okkama and blade (0.7.2) on PATH.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
cd "$here"
servers=("$@")
if [[ ${#servers[@]} == 0 ]]; then
    servers=(minio versitygw)
fi
status=0
for server in "${servers[@]}"; do
    echo "== $server"
    trap 'scripts/s3-server.sh stop '"$server" EXIT
    scripts/s3-server.sh start "$server"
    eval "$(scripts/s3-server.sh env "$server")"

    echo "-- okkama run -t tests/live.ok"
    if ! okkama run -t tests/live.ok; then
        status=1
        echo "-- $server log (last 50 lines)"
        docker logs "okkama-s3-$server" 2>&1 | tail -50 || true
    fi

    echo "-- quickstart through blade run in a clean project"
    app="$("$here/scripts/blade-project.sh" "$here/.test/live-quickstart" examples/quickstart.ok)"
    if (cd "$app" && blade build && blade run > ../output.txt); then
        diff -u examples/quickstart.expected "$here/.test/live-quickstart/output.txt" || status=1
    else
        status=1
    fi

    scripts/s3-server.sh stop "$server"
    trap - EXIT
done
[[ $status == 0 ]] && echo "live tests passed" || echo "LIVE TESTS FAILED" >&2
exit $status
