"""
Azure Batch Job Submission Script for OpenGATE Simulations
==========================================================
Submits GATE simulation tasks to an Azure Batch pool running
the opengatecollaboration/gate Docker container.

Prerequisites:
  pip install azure-batch azure-identity azure-storage-file-share

Usage:
  python submit_gate_job.py --macro mac/main.mac
  python submit_gate_job.py --macro mac/main.mac --alias "[nb,1000]"
  python submit_gate_job.py --macro mac/main.mac --tasks 10 --alias "[nb,{task_id}]"
"""

import argparse
import datetime
import os
import sys
import uuid

from azure.batch import BatchServiceClient
from azure.identity import DefaultAzureCredential
import requests as _requests
from azure.batch.models import (
    JobAddParameter,
    PoolInformation,
    TaskAddParameter,
    TaskContainerSettings,
    UserIdentity,
    AutoUserSpecification,
    ElevationLevel,
    AutoUserScope,
    OutputFile,
    OutputFileDestination,
    OutputFileBlobContainerDestination,
    OutputFileUploadOptions,
    OutputFileUploadCondition,
)


def parse_args():
    parser = argparse.ArgumentParser(
        description="Submit OpenGATE simulation jobs to Azure Batch"
    )
    parser.add_argument(
        "--batch-account-url",
        required=True,
        help="Batch account endpoint URL (e.g., https://<account>.<region>.batch.azure.com)",
    )
    parser.add_argument(
        "--pool-id",
        default="opengate-pool",
        help="Batch pool ID (default: opengate-pool)",
    )
    parser.add_argument(
        "--macro",
        required=True,
        help="Path to GATE macro file relative to input share (e.g., mac/main.mac)",
    )
    parser.add_argument(
        "--alias",
        default=None,
        help='GATE alias parameters (e.g., "[nb,1000]"). Use {task_id} placeholder for per-task values.',
    )
    parser.add_argument(
        "--tasks",
        type=int,
        default=1,
        help="Number of parallel tasks to submit (default: 1)",
    )
    parser.add_argument(
        "--job-id",
        default=None,
        help="Custom job ID (default: auto-generated)",
    )
    parser.add_argument(
        "--gate-image",
        default="opengatecollaboration/gate:9.2-docker",
        help="Docker image for GATE (default: opengatecollaboration/gate:9.2-docker)",
    )
    return parser.parse_args()


class _BatchCredentialWrapper:
    """Wrap azure-identity credential for the msrest-based BatchServiceClient."""

    _BATCH_RESOURCE = "https://batch.core.windows.net/.default"

    def __init__(self, credential):
        self._credential = credential

    def signed_session(self, session=None):
        if session is None:
            session = _requests.Session()
        token = self._credential.get_token(self._BATCH_RESOURCE)
        session.headers["Authorization"] = f"Bearer {token.token}"
        return session


def create_batch_client(batch_account_url: str) -> BatchServiceClient:
    """Create an authenticated Batch client using Managed Identity / Azure CLI credentials."""
    credential = DefaultAzureCredential()
    wrapped = _BatchCredentialWrapper(credential)
    return BatchServiceClient(wrapped, batch_url=batch_account_url)


def submit_job(client: BatchServiceClient, job_id: str, pool_id: str):
    """Create a Batch job."""
    job = JobAddParameter(
        id=job_id,
        pool_info=PoolInformation(pool_id=pool_id),
    )
    try:
        client.job.add(job)
        print(f"[OK] Job '{job_id}' created.")
    except Exception as e:
        if "JobExists" in str(e):
            print(f"[INFO] Job '{job_id}' already exists, adding tasks to it.")
        else:
            raise


def build_gate_command(macro: str, alias: str | None, task_index: int) -> str:
    """
    Build the Docker command to run GATE.

    Azure Batch mounts file shares under:
      /mnt/batch/tasks/fsmounts/<relativeMountPath>

    Input macros:   /mnt/batch/tasks/fsmounts/input/
    Results:        /mnt/batch/tasks/fsmounts/results/
    Benchmarks:     /mnt/batch/tasks/fsmounts/benchmarks/
    """
    # The container working directory is /APP (per OpenGATE Docker convention)
    # We copy input from the mounted share, run GATE, then copy output back
    input_mount = "/mnt/batch/tasks/fsmounts/input"
    results_mount = "/mnt/batch/tasks/fsmounts/results"

    # Build GATE command
    if alias:
        resolved_alias = alias.replace("{task_id}", str(task_index))
        gate_cmd = f'Gate -a {resolved_alias} {macro}'
    else:
        gate_cmd = f"Gate {macro}"

    # Full command:
    # 1. Source /etc/mybashrc to set up PATH, LD_LIBRARY_PATH for Gate/Geant4/ROOT
    #    (required because --entrypoint "" skips the default /runGate.sh which does this)
    # 2. Copy input files to /APP
    # 3. Run GATE
    # 4. Copy results back to the file share
    command = (
        f'/bin/bash -c "'
        f"source /etc/mybashrc && "
        f"cp -r {input_mount}/* /APP/ 2>/dev/null || true && "
        f"cd /APP && "
        f"mkdir -p {results_mount}/task_{task_index} && "
        f"{gate_cmd} && "
        f"cp -r /APP/output/* {results_mount}/task_{task_index}/ 2>/dev/null || "
        f"cp -r /APP/*.root {results_mount}/task_{task_index}/ 2>/dev/null || "
        f"cp -r /APP/*.txt {results_mount}/task_{task_index}/ 2>/dev/null || true"
        f'"'
    )

    return command


def submit_tasks(
    client: BatchServiceClient,
    job_id: str,
    macro: str,
    alias: str | None,
    num_tasks: int,
    gate_image: str,
):
    """Submit GATE simulation tasks to the Batch job."""
    tasks = []

    for i in range(num_tasks):
        task_id = f"gate-task-{i:04d}"
        command_line = build_gate_command(macro, alias, i)

        # Container settings — run in the OpenGATE Docker image
        # --entrypoint "" is REQUIRED because the GATE Docker image has
        # ENTRYPOINT ["/runGate.sh"] which would consume our bash command
        # as Gate arguments. We override it and source /etc/mybashrc instead
        # to set up the same environment (PATH, LD_LIBRARY_PATH).
        container_settings = TaskContainerSettings(
            image_name=gate_image,
            container_run_options=(
                '--rm --entrypoint "" '
                "-v /mnt/batch/tasks/fsmounts/input:/mnt/batch/tasks/fsmounts/input "
                "-v /mnt/batch/tasks/fsmounts/results:/mnt/batch/tasks/fsmounts/results "
                "-v /mnt/batch/tasks/fsmounts/benchmarks:/mnt/batch/tasks/fsmounts/benchmarks"
            ),
        )

        task = TaskAddParameter(
            id=task_id,
            command_line=command_line,
            container_settings=container_settings,
            user_identity=UserIdentity(
                auto_user=AutoUserSpecification(
                    scope=AutoUserScope.pool,
                    elevation_level=ElevationLevel.admin,
                ),
            ),
        )
        tasks.append(task)

    # Submit tasks in batches of 100 (Batch API limit)
    batch_size = 100
    for start in range(0, len(tasks), batch_size):
        batch = tasks[start : start + batch_size]
        client.task.add_collection(job_id, batch)
        print(f"[OK] Submitted tasks {start} to {start + len(batch) - 1}")

    print(f"[OK] Total {num_tasks} task(s) submitted to job '{job_id}'.")


def main():
    args = parse_args()

    job_id = args.job_id or f"gate-job-{datetime.datetime.now(datetime.UTC).strftime('%Y%m%d-%H%M%S')}-{uuid.uuid4().hex[:6]}"

    print("=" * 60)
    print("OpenGATE Azure Batch Job Submission")
    print("=" * 60)
    print(f"  Batch Account : {args.batch_account_url}")
    print(f"  Pool ID       : {args.pool_id}")
    print(f"  Job ID        : {job_id}")
    print(f"  Macro         : {args.macro}")
    print(f"  Alias         : {args.alias or 'None'}")
    print(f"  Tasks         : {args.tasks}")
    print(f"  Docker Image  : {args.gate_image}")
    print("=" * 60)

    # Create client with Managed Identity / DefaultAzureCredential
    client = create_batch_client(args.batch_account_url)

    # Submit job and tasks
    submit_job(client, job_id, args.pool_id)
    submit_tasks(client, job_id, args.macro, args.alias, args.tasks, args.gate_image)

    print()
    print("Monitor your job:")
    print(f"  az batch task list --job-id {job_id} --account-endpoint {args.batch_account_url}")
    print()
    print("Results will be written to the 'gate-results' Azure File Share.")


if __name__ == "__main__":
    main()
