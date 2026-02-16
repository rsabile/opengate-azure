# OpenGATE on Azure Batch (Docker)

Deploy Azure Batch with OpenGATE in Docker mode, using Azure File Shares for results and benchmarks.

## Architecture

![OpenGATE on Azure Batch Architecture](architecture.png)

### Data Flow

| Step | Action | Component |
|------|--------|-----------|
| ① | Deploy infrastructure via Bicep | Azure CLI → Resource Group |
| ② | Upload GATE macros | Azure CLI → `gate-input` File Share |
| ③ | Submit simulation job | Python SDK → Azure Batch |
| ④ | Download results | `gate-results` File Share → Local |

## Prerequisites

- [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) installed and logged in (`az login`)
- [Bicep CLI](https://learn.microsoft.com/azure/azure-resource-manager/bicep/install) (included in recent Azure CLI)
- Python 3.10+ (for the job submission script)
- `jq` installed (for the deployment script)

## Project Structure

```
docker/
  Dockerfile                # Multi-stage Dockerfile for GATE ARM64 build
infra/
  main.bicep                # Main Bicep template
  parameters.json           # Deployment parameters
  modules/
    acr.bicep               # Azure Container Registry
    storage.bicep            # Storage Account + File Shares
    batch.bicep              # Batch Account + Docker Pool
scripts/
  deploy.sh                 # Deployment script
  submit_gate_job.py         # GATE job submission
  file-share-ops.sh          # File upload/download
  requirements.txt           # Python dependencies
.github/
  workflows/
    build-and-deploy.yml     # CI/CD: Build ARM64 image + deploy infra
```

## Deployment

### 1. Deploy the Infrastructure

```bash
chmod +x scripts/deploy.sh
./scripts/deploy.sh rg-opengate-batch westeurope
```

This creates:
- An **Azure Container Registry (ACR)** to host custom Docker images (ARM64)
- A **Storage Account** with 3 File Shares:
  - `gate-input`: your GATE macros
  - `gate-results`: simulation results
  - `gate-benchmarks`: benchmark data
- A **Batch Account** with a Docker pool using the `opengatecollaboration/gate:9.2-docker` image

### 2. Upload Your GATE Macros

```bash
# Upload a macros folder
chmod +x scripts/file-share-ops.sh
./scripts/file-share-ops.sh upload <storage-account-name> ./my-macros/
```

### 3. Submit a Simulation Job

```bash
pip install -r scripts/requirements.txt

# Single task
python scripts/submit_gate_job.py \
  --batch-account-url https://<batch-endpoint> \
  --macro mac/main.mac

# 10 parallel tasks with alias
python scripts/submit_gate_job.py \
  --batch-account-url https://<batch-endpoint> \
  --macro mac/main.mac \
  --alias "[nb,{task_id}]" \
  --tasks 10
```

### 4. Download Results

```bash
./scripts/file-share-ops.sh download <storage-account-name> ./results/
```

## Configuration

Edit [infra/parameters.json](infra/parameters.json) to suit your needs:

| Parameter | Default | Description |
|-----------|---------|-------------|
| `vmSize` | `Standard_D4s_v3` | VM size (4 vCPU, 16 GB RAM) |
| `dedicatedNodeCount` | `2` | Number of dedicated nodes |
| `lowPriorityNodeCount` | `0` | Spot nodes (cheaper, preemptible) |
| `gateDockerImage` | `opengatecollaboration/gate:9.2-docker` | GATE Docker image |
| `fileShareQuotaGB` | `100` | File Share quota in GB |
| `acrSku` | `Basic` | ACR tier (Basic, Standard, Premium) |

### Reducing Costs

- Use **low-priority** (Spot) nodes: up to 80% savings
- Choose a smaller VM (`Standard_D2s_v3`) for lightweight simulations
- Configure **auto-scaling** to adapt the number of nodes to the workload

## OpenGATE Docker Image Commands

The `opengatecollaboration/gate:9.2-docker` Docker image uses a custom entrypoint:

```
ENTRYPOINT ["/runGate.sh"]   # Sources the environment + runs Gate
CMD [" mac/main.mac"]         # Default macro
WORKDIR /APP                  # Working directory
```

The `/runGate.sh` script does:
```bash
#!/bin/bash
source /etc/mybashrc    # Sets up PATH, LD_LIBRARY_PATH (Gate, Geant4, ROOT, CLHEP)
cd /APP
Gate $1
```

### Important: `--entrypoint ""` and `source /etc/mybashrc`

In Azure Batch, we need to run complex bash commands (file copying, etc.).
The default entrypoint (`/runGate.sh`) interprets all arguments as a Gate macro file,
which prevents running shell commands.

**Solution**: we use `--entrypoint ""` to disable the entrypoint and manually source
the environment:

```bash
/bin/bash -c "source /etc/mybashrc && cp -r /input/* /APP/ && cd /APP && Gate main.mac && cp -r /APP/output/* /results/"
```

### Local Usage

```bash
# Run a macro
docker run -i --rm -v $PWD:/APP opengatecollaboration/gate:9.2-docker mac/main.mac

# With aliases
docker run -i --rm -v $PWD:/APP opengatecollaboration/gate:9.2-docker "-a [nb,1000] mac/main.mac"
```

Reference: [OpenGATE Docker Documentation](https://opengate.readthedocs.io/en/latest/docker_gate.html)

## Building GATE for ARM64 (aarch64)

The official OpenGATE Docker images are **AMD64 only**. The `docker/Dockerfile` compiles GATE from source for ARM64 in a multi-stage build (Geant4 + ROOT + GATE).

### Build locally

```bash
# Build for ARM64 (requires Docker Buildx + QEMU on x86 hosts)
docker buildx create --use
docker buildx build --platform linux/arm64 -t gate:9.4-arm64 docker/

# Or build & load into local Docker (ARM host only)
docker build -t gate:9.4-arm64 docker/
```

### Build & push to ACR

```bash
# Login to your ACR
az acr login --name <acr-name>

# Build & push
docker buildx build --platform linux/arm64 \
  --push \
  -t <acr-login-server>/opengate-arm64:v9.4.1 \
  docker/
```

### Use the ARM64 image with Azure Batch

Update [infra/parameters.json](infra/parameters.json) to point to your ACR image:

```json
{
  "gateDockerImage": {
    "value": "<acr-login-server>/opengate-arm64:v9.4.1"
  },
  "vmSize": {
    "value": "Standard_D4pds_v6"
  }
}
```

ARM VM sizes on Azure: `Standard_D4pds_v6` (Cobalt 100, 4 vCPU ARM64), `Standard_D8pds_v6`, etc.

## CI/CD (GitHub Actions)

The workflow `.github/workflows/build-and-deploy.yml` automates:

1. **Infrastructure deployment** — deploys ACR + Storage + Batch via Bicep
2. **ARM64 Docker build** — compiles GATE and pushes to ACR

### Setup

Configure these GitHub repository secrets:

| Secret | Description |
|--------|-------------|
| `AZURE_CLIENT_ID` | Service Principal / Federated Identity client ID |
| `AZURE_TENANT_ID` | Azure AD tenant ID |
| `AZURE_SUBSCRIPTION_ID` | Azure subscription ID |

Use [OIDC federated credentials](https://learn.microsoft.com/azure/developer/github/connect-from-azure) (recommended) or a Service Principal.

### Trigger

- **Automatic**: push to `main` with changes in `docker/`, `infra/`, or `.github/workflows/`
- **Manual**: `Actions` → `Build GATE ARM64 & Deploy` → `Run workflow` (configure options)

### Workflow jobs

```
deploy-infra ───► build-and-push
  │                   │
  ├─ Create RG        ├─ az acr login
  ├─ Deploy Bicep     ├─ QEMU + Buildx setup
  └─ Output ACR info  └─ Build linux/arm64 → push to ACR
```

## Monitoring

```bash
# List tasks in a job
az batch task list --job-id <job-id> --account-endpoint <batch-endpoint>

# View task logs
az batch task file download \
  --job-id <job-id> \
  --task-id gate-task-0000 \
  --file-path stdout.txt \
  --destination ./stdout.txt \
  --account-endpoint <batch-endpoint>
```

---

## Complete Command Reference

All commands needed, from A to Z, to deploy and use the solution.

### Prerequisites & Installation

```bash
# 1. Log in to Azure
az login

# 2. Check active subscription
az account show --output table

# 3. Switch subscription if needed
az account set --subscription "<subscription-id>"

# 4. Install Python dependencies
pip install -r scripts/requirements.txt
```

### Infrastructure Deployment

```bash
# 5. Make the script executable
chmod +x scripts/deploy.sh

# 6. Deploy (creates Resource Group, Storage Account, Batch Account, Pool)
./scripts/deploy.sh rg-opengate-batch westeurope

# — OR deploy manually with Azure CLI —

# 6a. Create the Resource Group
az group create --name rg-opengate-batch --location westeurope

# 6b. Validate the Bicep template (what-if)
az deployment group what-if \
  --resource-group rg-opengate-batch \
  --template-file infra/main.bicep \
  --parameters infra/parameters.json \
  --parameters location=westeurope

# 6c. Deploy the Bicep template
az deployment group create \
  --resource-group rg-opengate-batch \
  --template-file infra/main.bicep \
  --parameters infra/parameters.json \
  --parameters location=westeurope \
  --output json
```

### File Management (File Shares)

```bash
# 7. Make the script executable
chmod +x scripts/file-share-ops.sh

# 8. Upload your GATE macros to the gate-input file share
./scripts/file-share-ops.sh upload <storage-account-name> ./my-macros/

# — OR upload directly via Azure CLI —
az storage file upload-batch \
  --account-name <storage-account-name> \
  --destination gate-input \
  --source ./my-macros/

# 9. List files in gate-results
./scripts/file-share-ops.sh list <storage-account-name>

# 10. Download results
./scripts/file-share-ops.sh download <storage-account-name> ./results/

# — OR download directly via Azure CLI —
az storage file download-batch \
  --account-name <storage-account-name> \
  --source gate-results \
  --destination ./results/

# 11. Download benchmarks
./scripts/file-share-ops.sh benchmarks <storage-account-name> ./benchmarks/
```

### GATE Job Submission

```bash
# 12. Submit a single task
python scripts/submit_gate_job.py \
  --batch-account-url https://<batch-endpoint> \
  --macro mac/main.mac

# 13. Submit with a GATE alias
python scripts/submit_gate_job.py \
  --batch-account-url https://<batch-endpoint> \
  --macro mac/main.mac \
  --alias "[nb,1000]"

# 14. Submit 10 parallel tasks with dynamic alias
python scripts/submit_gate_job.py \
  --batch-account-url https://<batch-endpoint> \
  --macro mac/main.mac \
  --alias "[nb,{task_id}]" \
  --tasks 10

# 15. Submit with a custom job ID
python scripts/submit_gate_job.py \
  --batch-account-url https://<batch-endpoint> \
  --macro mac/main.mac \
  --job-id my-test-job-01 \
  --tasks 5

# 16. Submit with a custom Docker image
python scripts/submit_gate_job.py \
  --batch-account-url https://<batch-endpoint> \
  --macro mac/main.mac \
  --gate-image opengatecollaboration/gate:9.3-docker

# 17. Submit with a specific pool
python scripts/submit_gate_job.py \
  --batch-account-url https://<batch-endpoint> \
  --pool-id my-custom-pool \
  --macro mac/main.mac
```

### Monitoring & Debugging

```bash
# 18. List all jobs
az batch job list \
  --account-endpoint <batch-endpoint> \
  --output table

# 19. List tasks in a job
az batch task list \
  --job-id <job-id> \
  --account-endpoint <batch-endpoint> \
  --output table

# 20. View a specific task status
az batch task show \
  --job-id <job-id> \
  --task-id gate-task-0000 \
  --account-endpoint <batch-endpoint>

# 21. Download task stdout
az batch task file download \
  --job-id <job-id> \
  --task-id gate-task-0000 \
  --file-path stdout.txt \
  --destination ./stdout.txt \
  --account-endpoint <batch-endpoint>

# 22. Download task stderr
az batch task file download \
  --job-id <job-id> \
  --task-id gate-task-0000 \
  --file-path stderr.txt \
  --destination ./stderr.txt \
  --account-endpoint <batch-endpoint>

# 23. List task files
az batch task file list \
  --job-id <job-id> \
  --task-id gate-task-0000 \
  --account-endpoint <batch-endpoint> \
  --output table

# 24. View pool node status
az batch node list \
  --pool-id opengate-pool \
  --account-endpoint <batch-endpoint> \
  --output table

# 25. View pool details (scaling, state)
az batch pool show \
  --pool-id opengate-pool \
  --account-endpoint <batch-endpoint>
```

### Local Docker (testing without Azure)

```bash
# 26. Run a GATE macro locally
docker run -i --rm -v $PWD:/APP opengatecollaboration/gate:9.2-docker mac/main.mac

# 27. Run with aliases
docker run -i --rm -v $PWD:/APP opengatecollaboration/gate:9.2-docker "-a [nb,1000] mac/main.mac"

# 28. Run with bash entrypoint (debug)
docker run -it --rm --entrypoint /bin/bash \
  -v $PWD:/APP opengatecollaboration/gate:9.2-docker

# 29. Reproduce Azure Batch behavior locally
docker run -i --rm --entrypoint "" \
  -v $PWD:/APP opengatecollaboration/gate:9.2-docker \
  /bin/bash -c "source /etc/mybashrc && cd /APP && Gate mac/main.mac"
```

### Cleanup

```bash
# 30. Delete a completed job
az batch job delete \
  --job-id <job-id> \
  --account-endpoint <batch-endpoint> \
  --yes

# 31. Delete all infrastructure (entire Resource Group)
az group delete --name rg-opengate-batch --yes --no-wait
```
