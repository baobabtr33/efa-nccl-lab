# Cloud-GPU

A self-directed lab to build, profile, and benchmark distributed GPU workloads
on cloud infrastructure — centered on AWS Elastic Fabric Adapter + NCCL, with
strict cost discipline ($200 hard cap across the whole project).

The work is organized as 9 progressive sections, each landing in its own
directory with a `README.md`, reproducible scripts, and a results plot.

## Sections

| # | Topic | Status |
|---|---|---|
| 0 | [Setup & cost guardrails](section_0_setup/README.md) | in progress |
| 1 | CUDA fundamentals (Colab / g4dn) | planned |
| 2 | cuBLAS, custom GEMM, tensor cores | planned |
| 3 | Nsight Systems + Nsight Compute | planned |
| 4 | Single-node multi-GPU NCCL | planned |
| 5 | Multi-node NCCL over EFA (centerpiece) | planned |
| 6 | AWS ParallelCluster + Slurm | planned |
| 7 | EKS + NVIDIA GPU Operator | planned |
| 8 | Distributed training (PyTorch DDP / FSDP) | planned |
| 9 | Cross-cloud comparison (Lambda / GCP) | stretch |

The full plan, budget breakdown, and per-section design notes live in
[`CLAUDE.md`](CLAUDE.md).

## Running anything in this repo

Every section assumes you have:

- AWS CLI v2 configured with an IAM admin user (not root).
- Resources tagged `Project=Cloud-GPU,Section=N` — required by the audit /
  destroy scripts.
- `scripts/audit.sh` and `scripts/destroy-all.sh` understood before launching
  anything billable.

## Cost discipline

This project's single biggest risk is forgetting a `p4d.24xlarge` overnight
($230+ wasted by morning on-demand). Two scripts guard against that:

- `scripts/audit.sh` — lists every billable resource across regions.
  Run before every logout.
- `scripts/destroy-all.sh` — nukes everything tagged `Project=Cloud-GPU`.
  Run when in doubt.

AWS Budgets are also configured at $50 / $100 / $150 thresholds plus a $20/day
spike alarm. Details in [`section_0_setup/README.md`](section_0_setup/README.md).
