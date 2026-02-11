#!/bin/bash
# ==============================================================================
# Upload GATE macros to Azure File Share and download results
# ==============================================================================
# Usage:
#   Upload macros:    ./file-share-ops.sh upload <storage-account> <local-macro-dir>
#   Download results: ./file-share-ops.sh download <storage-account> <local-output-dir>
#   List results:     ./file-share-ops.sh list <storage-account>
# ==============================================================================

set -euo pipefail

ACTION="${1:?Usage: $0 <upload|download|list> <storage-account> [local-dir]}"
STORAGE_ACCOUNT="${2:?Please provide the storage account name}"
LOCAL_DIR="${3:-.}"

case "${ACTION}" in
  upload)
    echo "Uploading GATE macros to 'gate-input' file share..."
    az storage file upload-batch \
      --account-name "${STORAGE_ACCOUNT}" \
      --destination "gate-input" \
      --source "${LOCAL_DIR}" \
      --output table
    echo "Upload complete."
    ;;

  download)
    echo "Downloading results from 'gate-results' file share..."
    mkdir -p "${LOCAL_DIR}"
    az storage file download-batch \
      --account-name "${STORAGE_ACCOUNT}" \
      --source "gate-results" \
      --destination "${LOCAL_DIR}" \
      --output table
    echo "Download complete. Results saved to: ${LOCAL_DIR}"
    ;;

  list)
    echo "Listing files in 'gate-results' file share..."
    az storage file list \
      --account-name "${STORAGE_ACCOUNT}" \
      --share-name "gate-results" \
      --output table
    ;;

  benchmarks)
    echo "Downloading benchmarks from 'gate-benchmarks' file share..."
    mkdir -p "${LOCAL_DIR}"
    az storage file download-batch \
      --account-name "${STORAGE_ACCOUNT}" \
      --source "gate-benchmarks" \
      --destination "${LOCAL_DIR}" \
      --output table
    echo "Download complete. Benchmarks saved to: ${LOCAL_DIR}"
    ;;

  *)
    echo "Unknown action: ${ACTION}"
    echo "Usage: $0 <upload|download|list|benchmarks> <storage-account> [local-dir]"
    exit 1
    ;;
esac
