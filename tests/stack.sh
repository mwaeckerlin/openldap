# Sourced by the runners of tests/: every compose stack of a runner belongs to
# the checkout. Its project name carries the hash of the path of the checkout,
# each of its containers carries that hash as the label openldap.e2e-owner and the
# run of the machine queue as claude.machine-run, one command of a stack runs at
# a time under its flock in build/, and a stack is removed only after its
# containers were listed and every one of them carries this checkout; a listing
# that fails keeps the stack. The image under test gets a tag of this checkout,
# so a build of another checkout cannot replace it under a running stack.

E2E_ROOT="$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")"
E2E_OWNER="$(printf '%s' "${E2E_ROOT}" | sha256sum | cut -c1-8)"
export E2E_OWNER
# the private image reference of this checkout, which the compose file requires from
# the first compose command on; stack_build builds the image under exactly this tag
export E2E_IMAGE="mwaeckerlin/openldap:e2e-${E2E_OWNER}"
# the helper images that tests/docker-compose.yml names with the owner in the tag
E2E_HELPER_IMAGES=(
    "mwaeckerlin/openldap-init-test:${E2E_OWNER}"
    "mwaeckerlin/openldap-client-test:${E2E_OWNER}"
    "mwaeckerlin/openldap-overlays-test:${E2E_OWNER}"
)

# stack_use <name>: the project of the stack <name> of this checkout, under its lock
stack_use() {
    export COMPOSE_PROJECT_NAME="$1-${E2E_OWNER}"
    local lock="${E2E_LOCK_DIR:-${E2E_ROOT}/build}/e2e-$1.lock"
    mkdir -p "$(dirname "${lock}")"
    exec 9> "${lock}"
    if ! flock -n 9; then
        echo "FAIL  another command of the stack $1 of this checkout runs"
        exit 1
    fi
}

# stack_owned: every container of the stack carries the owner label of this checkout
stack_owned() {
    local listing line
    if ! listing=$(docker ps -a --filter "label=com.docker.compose.project=${COMPOSE_PROJECT_NAME}" --format '{{.ID}} {{.Label "openldap.e2e-owner"}}'); then
        echo "the containers of the stack ${COMPOSE_PROJECT_NAME} could not be listed, so the stack stays" >&2
        return 1
    fi
    while IFS= read -r line; do
        [[ -z "${line}" ]] && continue
        if [[ "${line}" != *" "* || "${line#* }" != "${E2E_OWNER}" ]]; then
            echo "the stack ${COMPOSE_PROJECT_NAME} holds a container of another owner or without an owner and stays" >&2
            return 1
        fi
    done <<< "${listing}"
    stack_resources_owned volume || return 1
    stack_resources_owned network || return 1
}

# stack_resources_owned <volume|network>: every volume or network of the project, found
# by its compose label and by the name prefix of the project, carries the owner label of
# this checkout; compose down --volumes removes them, so a listing that fails, a row
# without a label and a row of another owner keep the whole stack
stack_resources_owned() {
    local kind="$1" rows line name filter
    for filter in "label=com.docker.compose.project=${COMPOSE_PROJECT_NAME}" "name=${COMPOSE_PROJECT_NAME}_"; do
        if ! rows=$(docker "${kind}" ls --filter "${filter}" --format '{{.Name}} {{.Label "openldap.e2e-owner"}}'); then
            echo "the ${kind}s of the stack ${COMPOSE_PROJECT_NAME} could not be listed, so the stack stays" >&2
            return 1
        fi
        while IFS= read -r line; do
            [[ -z "${line}" ]] && continue
            name="${line%% *}"
            # the name filter matches parts of names: only the names of this project count
            [[ "${filter}" == name=* && "${name}" != "${COMPOSE_PROJECT_NAME}_"* ]] && continue
            if [[ "${line}" != *" "* || "${line#* }" != "${E2E_OWNER}" ]]; then
                echo "the stack ${COMPOSE_PROJECT_NAME} holds the ${kind} ${name} of another owner or without an owner and stays" >&2
                return 1
            fi
        done <<< "${rows}"
    done
}

# stack_down: removes the stack of COMPOSE with its volumes, when it is this checkout's;
# the status is that of `compose down`
stack_down() {
    local status
    stack_owned || return 1
    "${COMPOSE[@]}" down --volumes --remove-orphans
    status=$?
    return "${status}"
}

# stack_build <image> <context>: builds the image under test from the Dockerfile
# of <context> under the tag of this checkout and exports the tag as E2E_IMAGE,
# which the compose file and the derived Dockerfiles use; the image of the stack
# comes from this build, never from the shared product tag
stack_build() {
    export E2E_IMAGE="$1:e2e-${E2E_OWNER}"
    docker build --tag "${E2E_IMAGE}" "$2" || return
    E2E_IMAGE_BUILT=1
}

# stack_image_remove: removes the tags of this checkout, the helper images of the
# compose file first and then the build under test, which leaves the image of the
# product tag; a helper tag that is absent is no error (a run that failed early
# never built it), a listing or a removal that fails fails the removal
stack_image_remove() {
    local tag listing status=0
    for tag in "${E2E_HELPER_IMAGES[@]}"; do
        if ! listing=$(docker image ls --quiet --filter "reference=${tag}"); then
            echo "the helper image ${tag} could not be listed, so it stays" >&2
            status=1
            continue
        fi
        [[ -z "${listing}" ]] && continue
        docker image rm "${tag}" > /dev/null || status=1
    done
    if [[ "${E2E_IMAGE_BUILT:-}" == 1 ]]; then
        docker image rm "${E2E_IMAGE}" > /dev/null || status=1
    fi
    return "${status}"
}

# stack_cleanup: the EXIT trap of a runner; a stack or an image that cannot be
# removed fails the run, whatever the status of the run was before
stack_cleanup() {
    local status=$?
    trap - EXIT
    if stack_down > /dev/null; then
        if ! stack_image_remove; then
            echo "FAIL  the image of this checkout could not be removed" >&2
            [[ ${status} -ne 0 ]] || status=1
        fi
    else
        echo "FAIL  the stack could not be removed" >&2
        [[ ${status} -ne 0 ]] || status=1
    fi
    exit "${status}"
}
