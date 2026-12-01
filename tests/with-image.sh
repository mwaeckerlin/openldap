#!/usr/bin/env bash
# Runs a check script against an image built for this checkout alone.
#
# The checks of the image (image contract, configuration validation) inspect and
# run the image they get. The product tag, such as mwaeckerlin/openldap, is shared by
# every checkout and every build on this machine, so another build could replace
# it between the build and the check. This script builds the Dockerfile of the
# checkout under a private tag, hands that tag to the check script as its
# argument, and removes the tag afterwards. The production build for the
# publication (`npm run build`) is not touched.
#
# Usage: tests/with-image.sh <image> <check script>

set -uo pipefail
cd "$(dirname "$0")/.."

IMAGE="${1:?usage: tests/with-image.sh <image> <check script>}"
SCRIPT="${2:?usage: tests/with-image.sh <image> <check script>}"

# the lock of the e2e runner of this checkout, held from the build until the
# tag is removed, so no e2e run and no other check of this checkout overlaps
source tests/stack.sh
stack_use openldap-e2e
TAG="${IMAGE}:check-${E2E_OWNER}"

CHILD=""

# removes the private tag; only a successful, empty listing means that it is absent
_remove_tag() {
    local listing
    if ! listing=$(docker image ls --quiet --filter "reference=${TAG}"); then
        echo "FAIL  the image ${TAG} could not be listed, so it stays" >&2
        return 1
    fi
    [[ -z "${listing}" ]] && return 0
    if ! docker image rm "${TAG}" > /dev/null; then
        echo "FAIL  the image ${TAG} could not be removed" >&2
        return 1
    fi
}

# the end of every path: after the check, after a failed build and after a signal; a failed
# removal turns a green run red, a red run keeps its status, and a further signal does not
# cut the cleanup short, so the lock of the stack stays held until cleanup finishes
_finish() {
    local status=$?
    trap '' INT TERM
    trap - EXIT
    _remove_tag || { [[ ${status} -ne 0 ]] || status=1; }
    exit "${status}"
}

# a signal lets the active child end by itself, and the status of the signal is kept
_interrupted() {
    [[ -z "${CHILD}" ]] || wait "${CHILD}" 2> /dev/null
    exit "$1"
}

# _run <command...>: runs the command as the child that the signal handlers know
_run() {
    local status
    "$@" &
    CHILD=$!
    wait "${CHILD}"
    status=$?
    CHILD=""
    return "${status}"
}

trap _finish EXIT
trap '_interrupted 130' INT
trap '_interrupted 143' TERM

_run docker build --tag "${TAG}" . || exit 1
_run bash "${SCRIPT}" "${TAG}"
exit $?
