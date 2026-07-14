#!/usr/bin/env sh
set -eu

if [ -z "${AZURE_RESOURCE_GROUP_NAME:-}" ] || [ -z "${AZURE_FUNCTION_NAME:-}" ]; then
  echo "Skipping post-provision reconcile because azd outputs are not available."
  exit 0
fi

if [ -n "${AZURE_FUNCTION_STORAGE_ACCOUNT_NAME:-}" ]; then
  attempt=0
  max_attempts=20
  while [ "$attempt" -lt "$max_attempts" ]; do
    if az storage container list --account-name "$AZURE_FUNCTION_STORAGE_ACCOUNT_NAME" --auth-mode login --output none >/dev/null 2>&1; then
      echo "Verified deployer access to the Function deployment storage account."
      break
    fi

    attempt=$((attempt + 1))
    sleep 15
  done

  if [ "$attempt" -ge "$max_attempts" ]; then
    echo "Timed out waiting for deployer access to storage account '$AZURE_FUNCTION_STORAGE_ACCOUNT_NAME'." >&2
    exit 1
  fi
fi

if [ "${IGA_RUN_POSTPROVISION_RECONCILE:-true}" = "false" ]; then
  echo "Post-provision reconcile is disabled."
  exit 0
fi

function_key="$(az functionapp keys list --name "$AZURE_FUNCTION_NAME" --resource-group "$AZURE_RESOURCE_GROUP_NAME" --query functionKeys.default -o tsv)"

if [ -z "$function_key" ]; then
  echo "Unable to retrieve a function key for the reconcile endpoint." >&2
  exit 1
fi

az rest \
  --method post \
  --url "https://${AZURE_FUNCTION_NAME}.azurewebsites.net/api/reconcile?code=${function_key}" \
  --headers 'Content-Type=application/json' \
  --body '{"planOnly":false,"reason":"postprovision"}' >/dev/null

echo "Triggered post-provision reconcile."
