#!/bin/bash
METAL3_DIR="$(dirname "$(readlink -f "${0}")")/../.."
export ACTION="verify_bmh_hardware"
"${METAL3_DIR}"/tests/run.sh