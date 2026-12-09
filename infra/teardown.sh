#!/usr/bin/env bash
# -----------------------------------------------------------------
# infra/teardown.sh
# WARNING: Deletes ALL resources in the resource group.
# For test/sandbox environments only. Never run in production.
# -----------------------------------------------------------------
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/params.env"

read -r -p "This will DELETE resource group '$RESOURCE_GROUP'. Type the group name to confirm: " CONFIRM
if [[ "$CONFIRM" != "$RESOURCE_GROUP" ]]; then
  echo "Aborted."
  exit 1
fi

az group delete --name "$RESOURCE_GROUP" --yes --no-wait
echo "Deletion initiated for: $RESOURCE_GROUP"