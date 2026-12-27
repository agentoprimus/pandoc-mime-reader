#!/bin/bash
# Runs the tests with the pandoc of several Linux distributions (needs Podman)
cd "$(dirname "$0")/.." || exit 1
for IMAGE in "${@:-debian:trixie-slim}"; do
	echo "== $IMAGE"
	podman --cgroup-manager=cgroupfs run --rm -v "$PWD:/x:ro" "docker.io/library/$IMAGE" sh -c '
		apt-get update -qq >/dev/null 2>&1
		apt-get install -y -qq --no-install-recommends pandoc python3 >/dev/null 2>&1
		python3 /x/tests/run.py pandoc
		python3 /x/tests/hostile.py pandoc
		pandoc lua /x/tests/random.lua 5000 2>&1 | grep -v WARNING' 2>&1 | tail -40
done
