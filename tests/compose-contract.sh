#!/usr/bin/env bash
# Compose contract: every port that the development stack and the example
# stack publish names its bind address through BIND_ADDRESS, with the
# loopback address as default, so a directory started with the example
# password is reachable from the local machine only.
#
# Usage: tests/compose-contract.sh

set -uo pipefail
cd "$(dirname "$0")/.."

PASS=0
FAIL=0
declare -a FAILED_NAMES

_pass() { PASS=$((PASS + 1)); echo "  PASS  $1"; }
_fail() { FAIL=$((FAIL + 1)); FAILED_NAMES+=("$1"); echo "  FAIL  $1: $2"; }

# prints the entries of every `ports:` list of the YAML text on stdin
_ports() {
    awk '
        /^[[:space:]]*ports:[[:space:]]*$/ { match($0, /^[[:space:]]*/); indent = RLENGTH; inside = 1; next }
        inside && /^[[:space:]]*-/ { match($0, /^[[:space:]]*/); if (RLENGTH > indent) { sub(/^[[:space:]]*-[[:space:]]*/, ""); print; next } }
        inside && /^[[:space:]]*$/ { next }
        { inside = 0 }
    '
}

_bound() {
    local name="$1" file="$2" ports
    ports=$(_ports < "${file}")
    if [[ -z "${ports}" ]]; then
        _fail "${name}" "no published port found in ${file}"
        return
    fi
    local open
    open=$(grep -v -F '${BIND_ADDRESS:-127.0.0.1}:' <<< "${ports}")
    if [[ -n "${open}" ]]; then
        _fail "${name}" "published without \${BIND_ADDRESS:-127.0.0.1} in ${file}: $(echo ${open})"
    else
        _pass "${name}"
    fi
}

echo "==> Compose contract: published ports stay on the loopback address by default"

_bound "docker-compose_ports_bound" docker-compose.yml
_bound "example_ports_bound" example/docker-compose.yaml

# the detection itself: an entry without a bind address must be found
if [[ -n "$(printf 'services:\n  x:\n    ports:\n      - "389:389"\n' | _ports | grep -v -F '${BIND_ADDRESS:-127.0.0.1}:')" ]]; then
    _pass "selftest_open_port_detected"
else
    _fail "selftest_open_port_detected" "an entry without a bind address was not found"
fi

echo ""
echo "==> Compose contract results: ${PASS} passed, ${FAIL} failed"
if [[ ${FAIL} -gt 0 ]]; then
    echo "==> Failed contracts: ${FAILED_NAMES[*]}"
    exit 1
fi
