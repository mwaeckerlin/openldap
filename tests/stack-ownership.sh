#!/usr/bin/env bash
# Ownership contract of tests/stack.sh and tests/run.sh, with a fake
# `docker` first in PATH: a stack is changed only when its containers were
# listed and every one of them carries this checkout's owner label, and only
# while the lock of the stack is free. A stack that cannot be removed stops the
# run, and the image under test comes from the build of this checkout. The fake
# docker records its calls; no stack is started.
#
# Usage: tests/stack-ownership.sh

set -uo pipefail
ROOT="$(dirname "$(dirname "$(realpath "$0")")")"
OWNER="$(printf '%s' "${ROOT}" | sha256sum | cut -c1-8)"
STACK="openldap-e2e"
RUNNER="run.sh"
IMAGE="mwaeckerlin/openldap"

PASS=0
FAIL=0
declare -a FAILED_NAMES

_pass() { PASS=$((PASS + 1)); echo "  PASS  $1"; }
_fail() { FAIL=$((FAIL + 1)); FAILED_NAMES+=("$1"); echo "  FAIL  $1: $2"; }

WORK=$(mktemp -d)
trap 'rm -rf "${WORK}"' EXIT
mkdir "${WORK}/bin"
cat > "${WORK}/bin/docker" << 'FAKE'
#!/usr/bin/env bash
echo "$* [project=${COMPOSE_PROJECT_NAME:-}]" >> "${FAKE_DOCKER_LOG}"
# the image tags that exist, as a file of FAKE_TAGSTATE: a build creates its tag at once (and may
# last FAKE_BUILD_SLEEP seconds), the listing finds it, the removal takes it away
if [[ -n "${FAKE_TAGSTATE:-}" ]]; then
    if [[ "$1" == build ]]; then
        args=("$@")
        for ((i = 0; i < ${#args[@]}; i++)); do
            [[ "${args[i]}" == --tag ]] && echo "${args[i+1]}" >> "${FAKE_TAGSTATE}"
        done
        [[ -n "${FAKE_BUILD_SLEEP:-}" ]] && timeout "${FAKE_BUILD_SLEEP}" tail -f /dev/null
    fi
    if [[ "$1 $2" == "image ls" ]]; then
        [[ "${FAKE_LS:-}" == fail ]] && exit 1
        for a in "$@"; do
            if [[ "${a}" == reference=* ]] && grep -qxF "${a#reference=}" "${FAKE_TAGSTATE}"; then echo "sha256:0123456789ab"; fi
        done
        exit 0
    fi
    if [[ "$1 $2" == "image rm" ]]; then
        [[ "${FAKE_RMI:-}" == fail ]] && exit 1
        grep -vxF "$3" "${FAKE_TAGSTATE}" > "${FAKE_TAGSTATE}.new"
        mv "${FAKE_TAGSTATE}.new" "${FAKE_TAGSTATE}"
        exit 0
    fi
fi
# like compose: a variable the compose file requires with ${VAR:?...} must be set and not empty
if [[ "$1" == compose ]]; then
    args=("$@")
    for ((i = 0; i < ${#args[@]}; i++)); do
        [[ "${args[i]}" == -f && -f "${args[i+1]:-}" ]] || continue
        for v in $(grep -o '\${[A-Za-z_][A-Za-z_0-9]*:?' "${args[i+1]}" | tr -d '${:?'); do
            if [[ -z "${!v:-}" ]]; then
                echo "required variable ${v} is missing a value" >&2
                exit 1
            fi
        done
    done
fi
if [[ "$1" == build && "${FAKE_BUILD:-}" == fail ]]; then
    exit 1
fi
if [[ "$1" == run && -n "${FAKE_RUN:-}" ]]; then
    exit "${FAKE_RUN}"
fi
if [[ "$1" == ps ]]; then
    case "${FAKE_PS}" in
        fail) exit 1 ;;
        own) echo "c1 ${FAKE_OWNER}" ;;
        foreign) echo "c1 ffffffff" ;;
        unlabelled) echo "c1 " ;;
        mixed) printf 'c1 %s\nc2 %s\nc3 \n' "${FAKE_OWNER}" "${FAKE_OWNER}" ;;
    esac
fi
if [[ "$*" == *" down "* && "${FAKE_DOWN:-}" == fail ]]; then
    exit 1
fi
if [[ "$1 $2" == "image rm" && "${FAKE_RMI:-}" == fail ]]; then
    exit 1
fi
if [[ "$1 $2" == "image rm" && -n "${FAKE_RMI_TAG:-}" && "$3" == "${FAKE_RMI_TAG}" ]]; then
    exit 1
fi
if [[ ( "$1" == volume || "$1" == network ) && "$2" == ls ]]; then
    # the idle volumes and networks of the project, as FAKE_VOL and FAKE_NET describe them
    mode="${FAKE_VOL:-none}"
    [[ "$1" == network ]] && mode="${FAKE_NET:-none}"
    # FAKE_VIA=label answers only the query by compose label, FAKE_VIA=name only the query by name
    [[ "$*" == *"--filter label="* && "${FAKE_VIA:-both}" == name ]] && exit 0
    [[ "$*" == *"--filter name="* && "${FAKE_VIA:-both}" == label ]] && exit 0
    case "${mode}" in
        unrelated) echo "x-${COMPOSE_PROJECT_NAME}_data " ;;
        fail) exit 1 ;;
        own) echo "${COMPOSE_PROJECT_NAME}_data ${FAKE_OWNER}" ;;
        foreign) echo "${COMPOSE_PROJECT_NAME}_data ffffffff" ;;
        absent) echo "${COMPOSE_PROJECT_NAME}_data " ;;
        mixed) printf '%s_data %s\n%s_more \n' "${COMPOSE_PROJECT_NAME}" "${FAKE_OWNER}" "${COMPOSE_PROJECT_NAME}" ;;
    esac
fi
if [[ "$1 $2" == "image ls" ]]; then
    [[ "${FAKE_LS:-}" == fail ]] && exit 1
    for tag in ${FAKE_IMAGES:-}; do
        [[ "$*" == *"reference=${tag}"* ]] && echo "sha256:0123456789ab"
    done
fi
exit 0
FAKE
chmod +x "${WORK}/bin/docker"
export PATH="${WORK}/bin:${PATH}"
export FAKE_DOCKER_LOG="${WORK}/docker.log"
export FAKE_OWNER="${OWNER}"
# the helper images of the compose file that exist in the fake docker
INIT_TAG="mwaeckerlin/openldap-init-test:${OWNER}"
CLIENT_TAG="mwaeckerlin/openldap-client-test:${OWNER}"
OVERLAYS_TAG="mwaeckerlin/openldap-overlays-test:${OWNER}"
export FAKE_IMAGES="${INIT_TAG} ${CLIENT_TAG} ${OVERLAYS_TAG}"
export E2E_LOCK_DIR="${WORK}/locks"

# a command of the fake log that changes a stack or builds an image
_changed() { grep -q -E '^(build |image |compose .* (down|up|run|build|rm|kill|start|restart|exec|stop))' "${FAKE_DOCKER_LOG}"; }

# _runner <listing> [fail]: runs the runner of tests/ with the fake listing, and a failing `compose down` when asked
_runner() {
    : > "${FAKE_DOCKER_LOG}"
    OUTPUT=$(FAKE_PS="$1" FAKE_DOWN="${2:-}" bash "${ROOT}/tests/${RUNNER}" 2>&1)
    STATUS=$?
}

echo "==> Ownership contract: tests/stack.sh"

# the helper itself: the own stack is removed under the project of the checkout
: > "${FAKE_DOCKER_LOG}"
OUTPUT=$(FAKE_PS=own bash -c 'source "$1/tests/stack.sh"; stack_use "$2"; COMPOSE=(docker compose -f x.yml); stack_down' _ "${ROOT}" "${STACK}" 2>&1)
if [[ $? -eq 0 ]] && grep -q "^compose -f x.yml down --volumes --remove-orphans \[project=${STACK}-${OWNER}\]" "${FAKE_DOCKER_LOG}"; then
    _pass "own_stack_is_removed_under_the_project_of_the_checkout"
else
    _fail "own_stack_is_removed_under_the_project_of_the_checkout" "${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi

# the runner keeps a stack it cannot list, one with a container of another owner,
# an entirely unlabelled one, and one whose own containers are followed by an unlabelled one
for listing in fail foreign unlabelled mixed; do
    _runner "${listing}"
    if [[ ${STATUS} -ne 0 ]] && ! _changed && [[ "${OUTPUT}" == *"could not be listed"* || "${OUTPUT}" == *"another owner"* ]]; then
        _pass "${RUNNER%.sh}_keeps_the_stack_on_a_${listing}_listing"
    else
        _fail "${RUNNER%.sh}_keeps_the_stack_on_a_${listing}_listing" "exit ${STATUS}: ${OUTPUT: -300}; $(cat "${FAKE_DOCKER_LOG}")"
    fi
done

# a cleanup at the start that fails: the runner builds and starts nothing
_runner own fail
if [[ ${STATUS} -ne 0 ]] && ! grep -q -E '^(build |compose .* (up|run|build))' "${FAKE_DOCKER_LOG}"; then
    _pass "${RUNNER%.sh}_does_not_start_the_stack_after_a_failed_cleanup"
else
    _fail "${RUNNER%.sh}_does_not_start_the_stack_after_a_failed_cleanup" "exit ${STATUS}: ${OUTPUT: -300}; $(cat "${FAKE_DOCKER_LOG}")"
fi

# the real runner start, with no image variable in the environment, runs the first compose
# command and reaches the build of the image under test
: > "${FAKE_DOCKER_LOG}"
OUTPUT=$(env -u E2E_IMAGE -u E2E_FIXTURE_IMAGE FAKE_PS=own FAKE_BUILD=fail bash "${ROOT}/tests/${RUNNER}" 2>&1)
if [[ ${STATUS:-0} -ge 0 && "${OUTPUT}" != *"required variable"* ]] \
    && grep -q "^compose .* down " "${FAKE_DOCKER_LOG}" && grep -q "^build --tag ${IMAGE}:e2e-${OWNER} " "${FAKE_DOCKER_LOG}"; then
    _pass "${RUNNER%.sh}_defines_every_required_compose_variable_before_the_first_compose_command"
else
    _fail "${RUNNER%.sh}_defines_every_required_compose_variable_before_the_first_compose_command" "${OUTPUT: -300}; $(cat "${FAKE_DOCKER_LOG}")"
fi

# the exit trap: a stack that cannot be removed fails a run that passed, keeps its image
# and the status of a run that failed; a removed stack takes its image tag with it
_trap() {
    : > "${FAKE_DOCKER_LOG}"
    OUTPUT=$(FAKE_PS=own FAKE_DOWN="$1" FAKE_RMI="${3:-}" bash -c 'source "$1/tests/stack.sh"; stack_use "$2"; COMPOSE=(docker compose -f x.yml); stack_build "$3" . > /dev/null; trap stack_cleanup EXIT; exit "$4"' _ "${ROOT}" "${STACK}" "${IMAGE}" "$2" 2>&1)
    STATUS=$?
}
_trap fail 0
if [[ ${STATUS} -eq 1 ]] && ! grep -q "^image rm" "${FAKE_DOCKER_LOG}"; then
    _pass "failed_cleanup_fails_a_passed_run_and_keeps_the_image"
else
    _fail "failed_cleanup_fails_a_passed_run_and_keeps_the_image" "exit ${STATUS}: ${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi
_trap fail 3
if [[ ${STATUS} -eq 3 ]]; then
    _pass "failed_cleanup_keeps_the_status_of_a_failed_run"
else
    _fail "failed_cleanup_keeps_the_status_of_a_failed_run" "exit ${STATUS}: ${OUTPUT}"
fi
_trap "" 0
if [[ ${STATUS} -eq 0 ]] && grep -q "^image rm ${IMAGE}:e2e-${OWNER} " "${FAKE_DOCKER_LOG}"; then
    _pass "removed_stack_takes_the_image_of_this_checkout_with_it"
else
    _fail "removed_stack_takes_the_image_of_this_checkout_with_it" "exit ${STATUS}: ${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi

# idle volumes and networks decide too, also when no container is left: compose down --volumes
# removes them, so a listing that fails, a row without an owner label, a foreign row and
# a mixed listing keep everything, and the real runner changes nothing
_resources() {
    : > "${FAKE_DOCKER_LOG}"
    OUTPUT=$(FAKE_PS=empty FAKE_VOL="$1" FAKE_NET="$2" FAKE_VIA="${3:-both}" bash "${ROOT}/tests/${RUNNER}" 2>&1)
    STATUS=$?
}
for mode in absent foreign mixed fail; do
    _resources "${mode}" none
    if [[ ${STATUS} -ne 0 ]] && ! _changed && [[ "${OUTPUT}" == *"volumes of the stack"*"could not be listed"* || "${OUTPUT}" == *"volume "*"another owner"* ]]; then
        _pass "${RUNNER%.sh}_keeps_the_stack_on_an_idle_${mode}_volume"
    else
        _fail "${RUNNER%.sh}_keeps_the_stack_on_an_idle_${mode}_volume" "exit ${STATUS}: ${OUTPUT: -300}; $(cat "${FAKE_DOCKER_LOG}")"
    fi
    _resources none "${mode}"
    if [[ ${STATUS} -ne 0 ]] && ! _changed && [[ "${OUTPUT}" == *"networks of the stack"*"could not be listed"* || "${OUTPUT}" == *"network "*"another owner"* ]]; then
        _pass "${RUNNER%.sh}_keeps_the_stack_on_an_idle_${mode}_network"
    else
        _fail "${RUNNER%.sh}_keeps_the_stack_on_an_idle_${mode}_network" "exit ${STATUS}: ${OUTPUT: -300}; $(cat "${FAKE_DOCKER_LOG}")"
    fi
done
# the name query alone: the label query answers successfully with nothing, and the volume or
# network found only by its <project>_ name is refused
for mode in absent foreign mixed fail; do
    _resources "${mode}" none name
    if [[ ${STATUS} -ne 0 ]] && ! _changed && [[ "${OUTPUT}" == *"volumes of the stack"*"could not be listed"* || "${OUTPUT}" == *"volume "*"another owner"* ]]; then
        _pass "${RUNNER%.sh}_keeps_the_stack_on_a_${mode}_volume_found_only_by_name"
    else
        _fail "${RUNNER%.sh}_keeps_the_stack_on_a_${mode}_volume_found_only_by_name" "exit ${STATUS}: ${OUTPUT: -300}; $(cat "${FAKE_DOCKER_LOG}")"
    fi
    _resources none "${mode}" name
    if [[ ${STATUS} -ne 0 ]] && ! _changed && [[ "${OUTPUT}" == *"networks of the stack"*"could not be listed"* || "${OUTPUT}" == *"network "*"another owner"* ]]; then
        _pass "${RUNNER%.sh}_keeps_the_stack_on_a_${mode}_network_found_only_by_name"
    else
        _fail "${RUNNER%.sh}_keeps_the_stack_on_a_${mode}_network_found_only_by_name" "exit ${STATUS}: ${OUTPUT: -300}; $(cat "${FAKE_DOCKER_LOG}")"
    fi
done
# an unrelated name that only contains the prefix of the project is ignored
: > "${FAKE_DOCKER_LOG}"
OUTPUT=$(FAKE_PS=empty FAKE_VOL=unrelated FAKE_NET=unrelated FAKE_VIA=name bash -c 'source "$1/tests/stack.sh"; stack_use "$2"; COMPOSE=(docker compose -f x.yml); stack_down' _ "${ROOT}" "${STACK}" 2>&1)
if [[ $? -eq 0 ]] && grep -q "^compose -f x.yml down --volumes --remove-orphans " "${FAKE_DOCKER_LOG}"; then
    _pass "name_that_only_contains_the_project_prefix_is_ignored"
else
    _fail "name_that_only_contains_the_project_prefix_is_ignored" "${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi
# the owned volumes and networks with no container: the stack is removed
: > "${FAKE_DOCKER_LOG}"
OUTPUT=$(FAKE_PS=empty FAKE_VOL=own FAKE_NET=own bash -c 'source "$1/tests/stack.sh"; stack_use "$2"; COMPOSE=(docker compose -f x.yml); stack_down' _ "${ROOT}" "${STACK}" 2>&1)
if [[ $? -eq 0 ]] && grep -q "^compose -f x.yml down --volumes --remove-orphans " "${FAKE_DOCKER_LOG}"; then
    _pass "idle_volumes_and_networks_of_this_checkout_are_removed_with_the_stack"
else
    _fail "idle_volumes_and_networks_of_this_checkout_are_removed_with_the_stack" "${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi
FAKE_VOL=own FAKE_NET=own _trap "" 0
if [[ ${STATUS} -eq 0 ]] && grep -q "^compose -f x.yml down " "${FAKE_DOCKER_LOG}"; then
    _pass "owned_resources_leave_a_green_cleanup_green"
else
    _fail "owned_resources_leave_a_green_cleanup_green" "exit ${STATUS}: ${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi
# negative control in a copy: without the resource check the same foreign volume does not keep the stack
mkdir -p "${WORK}/mutant/tests"
grep -v -E '^ +stack_resources_owned (volume|network) \|\| return 1$' "${ROOT}/tests/stack.sh" > "${WORK}/mutant/tests/stack.sh"
: > "${FAKE_DOCKER_LOG}"
FAKE_PS=empty FAKE_VOL=foreign bash -c 'source "$1/tests/stack.sh"; stack_use "$2"; COMPOSE=(docker compose -f x.yml); stack_down' _ "${WORK}/mutant" "${STACK}" > /dev/null 2>&1
if grep -q "^compose -f x.yml down " "${FAKE_DOCKER_LOG}"; then
    _pass "resource_check_is_what_keeps_a_stack_with_a_foreign_volume"
else
    _fail "resource_check_is_what_keeps_a_stack_with_a_foreign_volume" "the copy without the check kept the stack as well: $(cat "${FAKE_DOCKER_LOG}")"
fi

# an image tag that cannot be removed fails a run that passed and keeps the status of a run that failed
_trap "" 0 fail
if [[ ${STATUS} -eq 1 && "${OUTPUT}" == *"image of this checkout could not be removed"* ]]; then
    _pass "failed_image_removal_fails_a_passed_run"
else
    _fail "failed_image_removal_fails_a_passed_run" "exit ${STATUS}: ${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi
_trap "" 3 fail
if [[ ${STATUS} -eq 3 ]]; then
    _pass "failed_image_removal_keeps_the_status_of_a_failed_run"
else
    _fail "failed_image_removal_keeps_the_status_of_a_failed_run" "exit ${STATUS}: ${OUTPUT}"
fi

# the helper images of the compose file: removed with the stack of a green run, kept with a stack that stays
_helpers_removed() {
    grep -q "^image rm ${INIT_TAG} " "${FAKE_DOCKER_LOG}" && grep -q "^image rm ${CLIENT_TAG} " "${FAKE_DOCKER_LOG}" \
        && grep -q "^image rm ${OVERLAYS_TAG} " "${FAKE_DOCKER_LOG}"
}
_helpers_kept() { ! grep -q "^image rm ${INIT_TAG} \|^image rm ${CLIENT_TAG} \|^image rm ${OVERLAYS_TAG} " "${FAKE_DOCKER_LOG}"; }
_trap "" 0
if [[ ${STATUS} -eq 0 ]] && _helpers_removed; then
    _pass "helper_images_are_removed_after_a_green_run"
else
    _fail "helper_images_are_removed_after_a_green_run" "exit ${STATUS}: ${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi
_trap fail 0
if [[ ${STATUS} -eq 1 ]] && _helpers_kept; then
    _pass "failed_compose_down_keeps_the_helper_images"
else
    _fail "failed_compose_down_keeps_the_helper_images" "exit ${STATUS}: ${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi
FAKE_RMI_TAG="${CLIENT_TAG}" _trap "" 0
if [[ ${STATUS} -eq 1 && "${OUTPUT}" == *"could not be removed"* ]]; then
    _pass "failed_helper_image_removal_fails_a_green_run"
else
    _fail "failed_helper_image_removal_fails_a_green_run" "exit ${STATUS}: ${OUTPUT}"
fi
FAKE_RMI_TAG="${OVERLAYS_TAG}" _trap "" 3
if [[ ${STATUS} -eq 3 ]]; then
    _pass "failed_helper_image_removal_keeps_the_status_of_a_failed_run"
else
    _fail "failed_helper_image_removal_keeps_the_status_of_a_failed_run" "exit ${STATUS}: ${OUTPUT}"
fi
FAKE_LS=fail _trap "" 0
if [[ ${STATUS} -eq 1 && "${OUTPUT}" == *"could not be listed"* ]] && _helpers_kept; then
    _pass "failed_helper_image_listing_keeps_the_images_and_fails_the_run"
else
    _fail "failed_helper_image_listing_keeps_the_images_and_fails_the_run" "exit ${STATUS}: ${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi
FAKE_IMAGES="" _trap "" 0
if [[ ${STATUS} -eq 0 ]] && _helpers_kept; then
    _pass "absent_helper_images_are_no_error"
else
    _fail "absent_helper_images_are_no_error" "exit ${STATUS}: ${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi

# the image under test comes from a build of this checkout under its own tag
if grep -q "^build --tag ${IMAGE}:e2e-${OWNER} \. " "${FAKE_DOCKER_LOG}"; then
    _pass "image_under_test_is_built_under_the_tag_of_the_checkout"
else
    _fail "image_under_test_is_built_under_the_tag_of_the_checkout" "$(cat "${FAKE_DOCKER_LOG}")"
fi

# the checks of the image run against a build under a private tag, which is removed afterwards
: > "${FAKE_DOCKER_LOG}"
printf '#!/usr/bin/env bash\necho "checked $1" > "%s/checked"\n' "${WORK}" > "${WORK}/check.sh"
: > "${WORK}/tags"
OUTPUT=$(FAKE_TAGSTATE="${WORK}/tags" FAKE_PS=own bash "${ROOT}/tests/with-image.sh" "${IMAGE}" "${WORK}/check.sh" 2>&1)
if [[ $? -eq 0 ]] && grep -q "^build --tag ${IMAGE}:check-${OWNER} \." "${FAKE_DOCKER_LOG}" \
    && [[ "$(cat "${WORK}/checked")" == "checked ${IMAGE}:check-${OWNER}" ]] \
    && grep -q "^image rm ${IMAGE}:check-${OWNER}" "${FAKE_DOCKER_LOG}"; then
    _pass "image_checks_run_against_a_private_build_that_is_removed_afterwards"
else
    _fail "image_checks_run_against_a_private_build_that_is_removed_afterwards" "${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi

# a private build that cannot be removed fails a check that passed
: > "${FAKE_DOCKER_LOG}"
: > "${WORK}/tags"
OUTPUT=$(FAKE_TAGSTATE="${WORK}/tags" FAKE_RMI=fail bash "${ROOT}/tests/with-image.sh" "${IMAGE}" "${WORK}/check.sh" 2>&1)
if [[ $? -ne 0 && "${OUTPUT}" == *"could not be removed"* ]]; then
    _pass "failed_removal_of_the_private_build_fails_the_image_check"
else
    _fail "failed_removal_of_the_private_build_fails_the_image_check" "${OUTPUT}"
fi

# the contract scripts, run through their real functions: a docker command that fails establishes
# nothing about the image, a missing executable (127) is the pass, a present one fails
_contract() {
    OUTPUT=$(FAKE_RUN="$1" bash "${ROOT}/tests/$2" "${@:3}" 2>&1)
    STATUS=$?
}
_contract 125 image-contract.sh "${IMAGE}"
if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"is not established"* && "${OUTPUT}" != *"PASS  ${IMAGE}_no_sh"* ]]; then
    _pass "image_contract_fails_when_docker_run_fails"
else
    _fail "image_contract_fails_when_docker_run_fails" "exit ${STATUS}: ${OUTPUT: -300}"
fi
_contract 127 image-contract.sh "${IMAGE}"
if [[ ${STATUS} -eq 0 && "${OUTPUT}" == *"PASS  ${IMAGE}_no_sh"* ]]; then
    _pass "image_contract_passes_when_the_executable_is_not_found"
else
    _fail "image_contract_passes_when_the_executable_is_not_found" "exit ${STATUS}: ${OUTPUT: -300}"
fi
_contract 126 image-contract.sh "${IMAGE}"
if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"is not established"* && "${OUTPUT}" != *"PASS  ${IMAGE}_no_sh"* ]]; then
    _pass "image_contract_fails_when_the_executable_cannot_be_invoked"
else
    _fail "image_contract_fails_when_the_executable_cannot_be_invoked" "exit ${STATUS}: ${OUTPUT: -300}"
fi
_contract 0 image-contract.sh "${IMAGE}"
if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"image is not headless"* ]]; then
    _pass "image_contract_fails_when_the_executable_exists"
else
    _fail "image_contract_fails_when_the_executable_exists" "exit ${STATUS}: ${OUTPUT: -300}"
fi
_contract 125 config-validation.sh "${IMAGE}"
if [[ ${STATUS} -ne 0 && "${OUTPUT}" == *"FAIL  accept_defaults: the run ended with status 125 instead of 1"* ]]; then
    _pass "config_validation_fails_when_docker_run_fails"
else
    _fail "config_validation_fails_when_docker_run_fails" "exit ${STATUS}: ${OUTPUT: -300}"
fi

# static: every helper image of tests/ ends with an unprivileged USER, and every compose
# service of tests/ on an image that defaults to root sets `user:`
_unprivileged_dockerfile() {
    local last
    last=$(grep -E '^USER[[:space:]]' "$1" | tail -n 1 | awk '{print $2}')
    [[ -n "${last}" && ! "${last}" =~ ^(root|0)(:.*)?$ ]]
}
_root_default_services() {
    awk '
        function flush(   u) {
            if (svc == "") return
            u = usr; gsub(/"|\047/, "", u)
            # an explicit user: is authoritative; only without one the image decides
            if (u != "") { if (u ~ /^(root|0)(:.*)?$/) print FILENAME ": " svc " (user " u ")" }
            else if (img ~ /(very-base|alpine|debian|ubuntu|python|busybox)/) print FILENAME ": " svc
        }
        /^services:/ { ins = 1; next }
        /^[A-Za-z]/ { flush(); svc = ""; ins = 0 }
        ins && /^  [A-Za-z0-9_-]+:[[:space:]]*$/ { flush(); svc = $1; sub(":", "", svc); img = ""; usr = ""; next }
        ins && /^    image:/ { img = $2 }
        ins && /^    user:/ { usr = $2 }
        END { flush() }
    ' "$1"
}
printf 'FROM alpine\nUSER root\n' > "${WORK}/root.Dockerfile"
printf 'FROM alpine\nRUN true\n' > "${WORK}/none.Dockerfile"
printf 'FROM alpine\nUSER 102\n' > "${WORK}/ok.Dockerfile"
printf 'services:\n  helper:\n    image: alpine\n  other:\n    image: python:3.12-slim\n    user: "1000"\n' > "${WORK}/compose.yml"
if ! _unprivileged_dockerfile "${WORK}/root.Dockerfile" && ! _unprivileged_dockerfile "${WORK}/none.Dockerfile" \
    && _unprivileged_dockerfile "${WORK}/ok.Dockerfile" && [[ "$(_root_default_services "${WORK}/compose.yml")" == *": helper" ]] \
    && [[ "$(_root_default_services "${WORK}/compose.yml")" != *": other" ]]; then
    _pass "static_check_tells_root_helpers_from_unprivileged_ones"
else
    _fail "static_check_tells_root_helpers_from_unprivileged_ones" "the checks do not separate the fixtures"
fi
# an explicit user: decides, before any look at the image
printf 'services:\n  built:\n    build: .\n    user: root\n  foreign:\n    image: registry.example/tool\n    user: "0:0"\n  zero:\n    image: tool\n    user: 0\n  fine:\n    image: alpine\n    user: "10001:10001"\n  plain:\n    build: .\n' > "${WORK}/explicit.yml"
EXPLICIT="$(_root_default_services "${WORK}/explicit.yml")"
if [[ "${EXPLICIT}" == *": built (user root)"* && "${EXPLICIT}" == *": foreign (user 0:0)"* && "${EXPLICIT}" == *": zero (user 0)"* \
    && "${EXPLICIT}" != *": fine"* && "${EXPLICIT}" != *": plain"* ]]; then
    _pass "static_check_takes_an_explicit_user_as_authoritative"
else
    _fail "static_check_takes_an_explicit_user_as_authoritative" "${EXPLICIT}"
fi
ROOT_DOCKERFILES=""
while IFS= read -r dockerfile; do
    _unprivileged_dockerfile "${dockerfile}" || ROOT_DOCKERFILES+=" ${dockerfile#"${ROOT}"/}"
done < <(find "${ROOT}/tests" -iname 'Dockerfile*' -not -path '*/node_modules/*')
if [[ -z "${ROOT_DOCKERFILES}" ]]; then
    _pass "test_dockerfiles_end_with_an_unprivileged_user"
else
    _fail "test_dockerfiles_end_with_an_unprivileged_user" "no unprivileged USER at the end of:${ROOT_DOCKERFILES}"
fi
ROOT_SERVICES=""
while IFS= read -r compose; do
    ROOT_SERVICES+="$(_root_default_services "${compose}")"
done < <(find "${ROOT}/tests" -name 'docker-compose*.yml' -not -path '*/node_modules/*')
if [[ -z "${ROOT_SERVICES}" ]]; then
    _pass "test_compose_services_on_root_default_images_set_a_user"
else
    _fail "test_compose_services_on_root_default_images_set_a_user" "${ROOT_SERVICES}"
fi

# interrupts and failures through the real wrapper, with a fake docker that keeps the image tags in a file:
# a TERM during the build or during the contract leaves no tag behind and ends with 143, a failing
# lookup or removal during the interrupt is reported without losing that status
printf '#!/usr/bin/env bash\ntimeout 30 tail -f /dev/null\n' > "${WORK}/sleepy.sh"
printf '#!/usr/bin/env bash\nexit 3\n' > "${WORK}/red.sh"
TAGS="${WORK}/tags"
# _wrapper <check script> <wrapper command prefix> [VAR=value ...]
_wrapper() {
    local started=${SECONDS}
    : > "${TAGS}"
    : > "${FAKE_DOCKER_LOG}"
    OUTPUT=$(env FAKE_TAGSTATE="${TAGS}" FAKE_PS=own "${@:3}" ${2} bash "${ROOT}/tests/with-image.sh" "${IMAGE}" "$1" 2>&1)
    STATUS=$?
    OUTPUT="${OUTPUT} [after $((SECONDS - started)) s; docker calls: $(tr '\n' '|' < "${FAKE_DOCKER_LOG}")]"
}
_tag_left() { grep -q "^${IMAGE}:check-" "${TAGS}"; }
TERM2="timeout --preserve-status -s TERM 2"
_wrapper "${WORK}/check.sh" "${TERM2}" FAKE_BUILD_SLEEP=30
if [[ ${STATUS} -eq 143 ]] && ! _tag_left && grep -q "^image rm ${IMAGE}:check-${OWNER}" "${FAKE_DOCKER_LOG}"; then
    _pass "term_during_the_build_ends_with_143_and_leaves_no_tag"
else
    _fail "term_during_the_build_ends_with_143_and_leaves_no_tag" "exit ${STATUS}: ${OUTPUT}; tags: $(cat "${TAGS}")"
fi
_wrapper "${WORK}/sleepy.sh" "${TERM2}"
if [[ ${STATUS} -eq 143 ]] && ! _tag_left; then
    _pass "term_during_the_contract_ends_with_143_and_leaves_no_tag"
else
    _fail "term_during_the_contract_ends_with_143_and_leaves_no_tag" "exit ${STATUS}: ${OUTPUT}; tags: $(cat "${TAGS}")"
fi
_wrapper "${WORK}/sleepy.sh" "${TERM2}" FAKE_RMI=fail
if [[ ${STATUS} -eq 143 && "${OUTPUT}" == *"could not be removed"* ]] && _tag_left; then
    _pass "failed_removal_during_an_interrupt_is_reported_and_keeps_143"
else
    _fail "failed_removal_during_an_interrupt_is_reported_and_keeps_143" "exit ${STATUS}: ${OUTPUT}; tags: $(cat "${TAGS}")"
fi
_wrapper "${WORK}/sleepy.sh" "${TERM2}" FAKE_LS=fail
if [[ ${STATUS} -eq 143 && "${OUTPUT}" == *"could not be listed"* ]] && _tag_left; then
    _pass "failed_lookup_during_an_interrupt_is_reported_and_keeps_143"
else
    _fail "failed_lookup_during_an_interrupt_is_reported_and_keeps_143" "exit ${STATUS}: ${OUTPUT}; tags: $(cat "${TAGS}")"
fi
_wrapper "${WORK}/red.sh" ""
if [[ ${STATUS} -eq 3 ]] && ! _tag_left; then
    _pass "failed_check_keeps_its_status_and_leaves_no_tag"
else
    _fail "failed_check_keeps_its_status_and_leaves_no_tag" "exit ${STATUS}: ${OUTPUT}; tags: $(cat "${TAGS}")"
fi
_wrapper "${WORK}/check.sh" "" FAKE_LS=fail
if [[ ${STATUS} -eq 1 && "${OUTPUT}" == *"could not be listed"* ]]; then
    _pass "failed_lookup_turns_a_green_check_red"
else
    _fail "failed_lookup_turns_a_green_check_red" "exit ${STATUS}: ${OUTPUT}"
fi
# negative control in a copy: without the traps the same interrupt leaves the tag behind
mkdir -p "${WORK}/untrapped/tests"
cp "${ROOT}/tests/stack.sh" "${WORK}/untrapped/tests/stack.sh"
grep -v -E '^trap ' "${ROOT}/tests/with-image.sh" > "${WORK}/untrapped/tests/with-image.sh"
: > "${TAGS}"
OUTPUT=$(env FAKE_TAGSTATE="${TAGS}" FAKE_PS=own FAKE_BUILD_SLEEP=30 timeout --preserve-status -s TERM 2 bash "${WORK}/untrapped/tests/with-image.sh" "${IMAGE}" "${WORK}/check.sh" 2>&1)
if _tag_left; then
    _pass "traps_are_what_removes_the_tag_after_an_interrupt"
else
    _fail "traps_are_what_removes_the_tag_after_an_interrupt" "the copy without the traps left no tag either: ${OUTPUT}"
fi

# the lock of the stack is held: the runner touches nothing
mkdir -p "${E2E_LOCK_DIR}"
exec 8> "${E2E_LOCK_DIR}/e2e-${STACK}.lock"
flock -n 8
_runner own
if [[ ${STATUS} -ne 0 ]] && [[ ! -s "${FAKE_DOCKER_LOG}" ]] && [[ "${OUTPUT}" == *"another command of the stack ${STACK}"* ]]; then
    _pass "${RUNNER%.sh}_changes_nothing_while_the_lock_is_held"
else
    _fail "${RUNNER%.sh}_changes_nothing_while_the_lock_is_held" "exit ${STATUS}: ${OUTPUT: -300}; $(cat "${FAKE_DOCKER_LOG}")"
fi
: > "${FAKE_DOCKER_LOG}"
OUTPUT=$(bash "${ROOT}/tests/with-image.sh" "${IMAGE}" "${WORK}/check.sh" 2>&1)
if [[ $? -ne 0 && ! -s "${FAKE_DOCKER_LOG}" && "${OUTPUT}" == *"another command of the"* ]]; then
    _pass "image_check_changes_nothing_while_the_lock_is_held"
else
    _fail "image_check_changes_nothing_while_the_lock_is_held" "${OUTPUT}; $(cat "${FAKE_DOCKER_LOG}")"
fi
exec 8>&-

echo ""
echo "==> Ownership contract results: ${PASS} passed, ${FAIL} failed"
if [[ ${FAIL} -gt 0 ]]; then
    echo "==> Failed contracts: ${FAILED_NAMES[*]}"
    exit 1
fi
