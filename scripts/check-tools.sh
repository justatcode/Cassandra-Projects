#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "$0")/lib.sh"
require_commands docker kubectl helm kind openssl

printf 'Required commands are installed.\n'
printf 'Docker context: '
docker context show
printf 'Helm: '
helm version --short
printf 'Kind: '
kind version
