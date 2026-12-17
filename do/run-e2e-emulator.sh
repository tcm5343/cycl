#!/usr/bin/env bash

# Runs e2e/tests against a throwaway AWS Emulator container instead of AWS: deploys e2e/infra into it, runs the tests,
# then removes it. Needs no AWS account.

set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
port=9297  # the emulator's default
account_id=000000000000  # the emulator's only account

# Nothing from the caller's AWS setup may leak in and point the CDK or the tests at a real account: for example, a
# service specific AWS_ENDPOINT_URL_CLOUDFORMATION would take precedence over AWS_ENDPOINT_URL.
unset "${!AWS_@}"

image="$(docker build --quiet "${root}/e2e/emulator")"

work="$(mktemp -d)"
container=''
cleanup() {
  local status=$?
  if [[ -n ${container} ]]; then
    # on any failure (startup, deploy or tests), show what the emulator logged: in CI it's the only record of it
    if (( status != 0 )); then
      echo "--- emulator logs ---" >&2
      docker logs "${container}" >&2 || true
    fi
    docker rm --force "${container}" > /dev/null 2>&1 || true
  fi
  rm -rf "${work}"
}
trap cleanup EXIT

# The emulator writes its credentials and certificate under $HOME, as the caller's user so they can be read here.
# Mounting at the same path inside the container keeps the paths in its config file correct on the host.
# No --rm: a container that exits would be removed along with its logs, before cleanup can print them.
container="$(docker run --detach --user "$(id -u):$(id -g)" --publish "127.0.0.1:${port}:${port}" \
  --env HOME="${work}" --volume "${work}:${work}" "${image}")"

emulator_dir="${work}/.aws/emulator/${port}"
for attempt in {1..30}; do
  curl --silent --fail --cacert "${emulator_dir}/ca.pem" "https://127.0.0.1:${port}/__admin/health" > /dev/null 2>&1 && break
  [[ "$(docker inspect --format '{{.State.Running}}' "${container}")" == true ]] \
    || { echo "the emulator exited before becoming healthy" >&2; exit 1; }
  (( attempt < 30 )) || { echo "the emulator did not become healthy" >&2; exit 1; }
  sleep 1
done

export AWS_ENDPOINT_URL="https://127.0.0.1:${port}"
export AWS_CONFIG_FILE="${emulator_dir}/config"
export AWS_SHARED_CREDENTIALS_FILE="${emulator_dir}/emulator_credentials"
export AWS_CA_BUNDLE="${emulator_dir}/ca.pem"
export NODE_EXTRA_CA_CERTS="${emulator_dir}/ca.pem"  # the CDK CLI
export AWS_EC2_METADATA_DISABLED=true

# The latest CDK CLI, whatever is installed globally: an older one can't read what a newer aws-cdk-lib synthesizes.
# Not aws-cdk@2, which npx satisfies with an old global install.
run_cdk() {
  (
    cd "${root}/e2e/infra"
    PYTHONPATH=. uv run --isolated --locked --only-group e2e-infra npx --yes aws-cdk@latest "$@" --context accountId="${account_id}"
  )
}

# The same two phase deploy as build-e2e-infra.sh, without BootstrapE2EStack (GitHub's access to the real account)
run_cdk bootstrap --output "${work}/cdk.bootstrap" "aws://${account_id}/us-east-1" "aws://${account_id}/us-west-2"

run_cdk synth --quiet --output "${work}/cdk.out"
run_cdk deploy --app "${work}/cdk.out" 'CyclicStage/**' 'AcyclicStage/**' --ci --require-approval never

run_cdk synth --quiet --output "${work}/cdk.cycle.out" --context create_cycle=true
# --method=direct (UpdateStack): creating the cycle only adds an output, and the emulator's change sets report that as
# no changes, unlike CloudFormation. Remove the flag once the pinned version fixes this, cause 2 of
# https://github.com/aws/aws-emulator/blob/main/issues/things-that-do-not-work/20261117T184012Z-cloudformation-9-net-new-cloudformation-causes-change-sets-miss.md
run_cdk deploy --app "${work}/cdk.cycle.out" 'CyclicStage/**' --ci --require-approval never --method=direct

make -C "${root}" run-e2e
