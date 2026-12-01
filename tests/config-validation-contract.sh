#!/usr/bin/env bash
# Config validation contract: an acceptance case of tests/config-validation.sh
# passes only on exit 1 with the `health check:` diagnostic. A fake docker
# first in the PATH answers every case of the script; the case `accept_defaults`
# gets the scripted status and output.
#
# Usage: tests/config-validation-contract.sh

set -uo pipefail
cd "$(dirname "$0")/.."

PASS=0
FAIL=0
declare -a FAILED_NAMES

_pass() { PASS=$((PASS + 1)); echo "  PASS  $1"; }
_fail() { FAIL=$((FAIL + 1)); FAILED_NAMES+=("$1"); echo "  FAIL  $1: $2"; }

WORK=$(mktemp -d)
trap 'rm -rf "${WORK}"' EXIT
mkdir "${WORK}/bin"
cat > "${WORK}/bin/docker" <<'EOF'
#!/bin/sh
case "$1" in
    image) exit 0 ;;
esac
extra=0
for argument in "$@"; do
    case "${argument}" in
        -e) extra=$((extra + 1)) ;;
    esac
done
if [ "${extra}" -eq 1 ]; then
    printf '%s' "${FAKE_OUT}"
    exit "${FAKE_RC}"
fi
echo "invalid VARIABLE"
exit 1
EOF
chmod +x "${WORK}/bin/docker"

# prints the result line of accept_defaults for a scripted status and output
_defaults() {
    env PATH="${WORK}/bin:${PATH}" FAKE_RC="$1" FAKE_OUT="$2" bash tests/config-validation.sh fake-image 2>&1 | grep -E '^  (PASS|FAIL)  accept_defaults'
}

echo "==> Config validation contract"

line=$(_defaults 137 "")
[[ "${line}" == *FAIL* ]] && _pass "killed_run_without_output_fails" || _fail "killed_run_without_output_fails" "${line:-no result line}"

line=$(_defaults 1 "")
[[ "${line}" == *FAIL* ]] && _pass "failed_run_without_diagnostic_fails" || _fail "failed_run_without_diagnostic_fails" "${line:-no result line}"

line=$(_defaults 0 "health check: bind succeeded")
[[ "${line}" == *FAIL* ]] && _pass "exit_0_fails" || _fail "exit_0_fails" "${line:-no result line}"

line=$(_defaults 1 $'health check: no server\n**** ERROR: boom')
[[ "${line}" == *FAIL* ]] && _pass "error_output_fails" || _fail "error_output_fails" "${line:-no result line}"

line=$(_defaults 1 "health check: bind as cn=admin,dc=example,dc=com on port 389 failed")
[[ "${line}" == *PASS* ]] && _pass "expected_outcome_passes" || _fail "expected_outcome_passes" "${line:-no result line}"

echo ""
echo "==> Config validation contract results: ${PASS} passed, ${FAIL} failed"
if [[ ${FAIL} -gt 0 ]]; then
    echo "==> Failed contracts: ${FAILED_NAMES[*]}"
    exit 1
fi
