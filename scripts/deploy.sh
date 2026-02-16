#!/bin/bash
# ==============================================================================
# Deploy OpenGATE Azure Batch Infrastructure
# ==============================================================================
# Usage:
#   ./deploy.sh <resource-group-name> [location]
#
# Example:
#   ./deploy.sh rg-opengate-batch westeurope
# ==============================================================================

set -euo pipefail

RESOURCE_GROUP="${1:?Usage: $0 <resource-group-name> [location]}"
LOCATION="${2:-westeurope}"
DEPLOYMENT_NAME="opengate-batch-$(date +%Y%m%d-%H%M%S)"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INFRA_DIR="${SCRIPT_DIR}/../infra"

echo "============================================================"
echo " OpenGATE Azure Batch - Deployment"
echo "============================================================"
echo "  Resource Group  : ${RESOURCE_GROUP}"
echo "  Location        : ${LOCATION}"
echo "  Deployment Name : ${DEPLOYMENT_NAME}"
echo "============================================================"

# 1. Create Resource Group
echo "[1/4] Creating resource group '${RESOURCE_GROUP}'..."
az group create \
  --name "${RESOURCE_GROUP}" \
  --location "${LOCATION}" \
  --output none

# 2. Validate deployment (what-if)
echo "[2/4] Validating deployment (what-if)..."
az deployment group what-if \
  --name "${DEPLOYMENT_NAME}" \
  --resource-group "${RESOURCE_GROUP}" \
  --template-file "${INFRA_DIR}/main.bicep" \
  --parameters "${INFRA_DIR}/parameters.json" \
  --parameters location="${LOCATION}"

# 3. Prompt for confirmation
echo ""
read -p "Proceed with deployment? (y/N): " CONFIRM
if [[ "${CONFIRM}" != "y" && "${CONFIRM}" != "Y" ]]; then
  echo "Deployment cancelled."
  exit 0
fi

# 4. Deploy
echo "[3/4] Deploying infrastructure..."
DEPLOYMENT_OUTPUT=$(az deployment group create \
  --name "${DEPLOYMENT_NAME}" \
  --resource-group "${RESOURCE_GROUP}" \
  --template-file "${INFRA_DIR}/main.bicep" \
  --parameters "${INFRA_DIR}/parameters.json" \
  --parameters location="${LOCATION}" \
  --output json)

# 5. Extract outputs
echo "[4/4] Deployment complete! Extracting outputs..."

STORAGE_ACCOUNT=$(echo "${DEPLOYMENT_OUTPUT}" | jq -r '.properties.outputs.storageAccountName.value')
BATCH_ACCOUNT=$(echo "${DEPLOYMENT_OUTPUT}" | jq -r '.properties.outputs.batchAccountName.value')
BATCH_ENDPOINT=$(echo "${DEPLOYMENT_OUTPUT}" | jq -r '.properties.outputs.batchAccountEndpoint.value')
POOL_NAME=$(echo "${DEPLOYMENT_OUTPUT}" | jq -r '.properties.outputs.poolName.value')
FILE_SHARE=$(echo "${DEPLOYMENT_OUTPUT}" | jq -r '.properties.outputs.fileShareName.value')
ACR_LOGIN_SERVER=$(echo "${DEPLOYMENT_OUTPUT}" | jq -r '.properties.outputs.acrLoginServer.value')
ACR_NAME=$(echo "${DEPLOYMENT_OUTPUT}" | jq -r '.properties.outputs.acrName.value')

echo ""
echo "============================================================"
echo " Deployment Successful!"
echo "============================================================"
echo "  Storage Account  : ${STORAGE_ACCOUNT}"
echo "  Batch Account    : ${BATCH_ACCOUNT}"
echo "  Batch Endpoint   : https://${BATCH_ENDPOINT}"
echo "  Pool Name        : ${POOL_NAME}"
echo "  File Share       : ${FILE_SHARE}"
echo "  ACR Login Server : ${ACR_LOGIN_SERVER}"
echo "  ACR Name         : ${ACR_NAME}"
echo "============================================================"
echo ""
echo "Next steps:"
echo ""
echo "  1. Upload your GATE macros to the 'gate-input' file share:"
echo "     az storage file upload-batch \\"
echo "       --account-name ${STORAGE_ACCOUNT} \\"
echo "       --destination gate-input \\"
echo "       --source ./your-macros-folder"
echo ""
echo "  2. Submit a simulation job:"
echo "     pip install -r scripts/requirements.txt"
echo "     python scripts/submit_gate_job.py \\"
echo "       --batch-account-url https://${BATCH_ENDPOINT} \\"
echo "       --macro mac/main.mac \\"
echo "       --tasks 10"
echo ""
echo "  3. Download results from the 'gate-results' file share:"
echo "     az storage file download-batch \\"
echo "       --account-name ${STORAGE_ACCOUNT} \\"
echo "       --source gate-results \\"
echo "       --destination ./results"
echo ""
