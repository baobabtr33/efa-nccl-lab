# Cloud-GPU: EFA + NCCL Profiling Lab

A self-contained learning project to build, profile, and benchmark distributed GPU
workloads on cloud infrastructure — starting with AWS EFA + NCCL, structured as a
public GitHub repo + blog series for ML-infra job applications.

## Owner & context

- **Author:** MS student, ~3 YoE, applying to ML-infra / GPU-systems / distributed-training roles.
- **Location:** Korea. Default dev region `ap-northeast-2` (Seoul) for SSH latency.
  Fall back to `us-east-1` when a quota or spot price blocks Seoul.
- **Local hardware:** Apple Silicon Mac. No local CUDA — all GPU work is cloud or Colab.
- **Deliverable:** public GitHub repo with reproducible scripts + 3–5 blog posts.
  Optimize every section for "could a recruiter skim this and immediately see the signal?"

## Budget: hard cap $200 USD

This is the single most important constraint. Every section below has a stated cost
budget. **If projected cost exceeds the section budget, stop and re-plan — do not
"just run it and see."** Treat dollars like a code review: justify the spend.

| Section | Budget | Notes |
|---|---|---|
| 0–3 (setup, CUDA, cuBLAS, Nsight) | ~$5 | mostly Colab free + g4dn.xlarge spot bursts |
| 4 (single-node multi-GPU NCCL) | ~$15 | g5.12xlarge spot, ≤4 hrs cumulative |
| 5 (multi-node EFA, the centerpiece) | ~$60 | cheap path (2× g5.8xlarge spot) + 1 splurge run (2× p4d spot, 1 hr) |
| 6 (ParallelCluster + Slurm) | ~$20 | head node t3.medium 24/7 is the silent killer — turn off |
| 7 (EKS + NVIDIA GPU Operator) | ~$20 | EKS control plane is $0.10/hr = $73/mo — destroy cluster between sessions |
| 8 (distributed training workloads) | ~$40 | reuse cluster from §6 |
| 9 (cross-cloud, Lambda/GCP) | stretch | only if budget remains |
| Reserve for mistakes | ~$40 | you will leave something running. plan for it. |

**Non-negotiable cost guardrails (build these in §0 before anything else):**
1. AWS Budget alarm at $50, $100, $150 with SNS → email.
2. `make destroy-all` target that nukes every resource the project creates.
3. Every instance launch script sets a shutdown timer (`shutdown -h +120` in user-data) as a backstop.
4. Never leave a NAT Gateway or EKS control plane running overnight.
5. End every work session with `./scripts/audit.sh` that lists every billable resource across regions.

## Repo layout

```
Cloud-GPU/
├── CLAUDE.md                  # this file
├── README.md                  # public-facing intro, links blog posts
├── section_0_setup/           # AWS account hardening, quota requests, cost guards
├── section_1_cuda/            # vector add → matmul, run on Colab + g4dn
├── section_2_cublas/          # build your own gemm, compare cuBLAS, tensor cores
├── section_3_nsight/          # Nsight Systems + Compute on §1/§2 workloads
├── section_4_nccl_single/     # NCCL on one node, NVLink vs PCIe
├── section_5_nccl_efa/        # the centerpiece: NCCL over EFA, multi-node
├── section_6_slurm/           # AWS ParallelCluster, sbatch jobs
├── section_7_k8s_operator/    # EKS + NVIDIA GPU Operator
├── section_8_training/        # DDP / FSDP on cluster from §6
├── section_9_xcloud/          # Lambda Labs / GCP A3, comparison
├── infra/                     # shared Terraform / CloudFormation modules
├── scripts/                   # audit.sh, destroy-all.sh, spot-price-check.sh
└── blog/                      # markdown drafts of writeups
```

Each section directory has its own `README.md` with: goal, prerequisites, exact
commands to reproduce, cost actually incurred, results (plots, numbers), and
"what surprised me." That last section is what recruiters skim.

---

## Section 0 — Setup & cost guardrails (week 1, $0)

Do this **before** requesting any GPU quota.

- AWS root account → MFA → IAM admin user → never use root again.
- AWS Budgets: alarms at $50/$100/$150 + a $20/day spike alarm.
- Service Quotas page: submit increase requests **in parallel** for:
  - `Running On-Demand G and VT instances` → 64 vCPU (for g5.8xlarge × 2)
  - `All G and VT Spot Instance Requests` → 128 vCPU
  - `Running On-Demand P instances` → 96 vCPU (for one p4d.24xlarge run)
  - `All P Spot Instance Requests` → 192 vCPU (for two p4d if needed)
  - Submit in **both** `ap-northeast-2` and `us-east-1`. p4d quota in Seoul
    is harder to get; us-east-1 is the fallback.
- Build `scripts/audit.sh` — iterates every region, lists every running EC2,
  EBS volume, NAT Gateway, EKS cluster, Elastic IP. Run before logging off.
- Build `scripts/destroy-all.sh` — one command nukes everything tagged
  `Project=Cloud-GPU`. Tag everything from day 1.

**Quota requests can take 1–3 weeks** — they are the critical-path bottleneck,
not money. Submit them on day 1; do §1–3 on Colab while you wait.

## Section 1 — CUDA fundamentals (week 1–2, ~$2)

Goal: write CUDA from scratch, understand the memory hierarchy, launch config, occupancy.

- Run on **Colab free tier (T4)** first. No cost, fastest iteration.
- Burst to **g4dn.xlarge spot** (~$0.16/hr in us-east-1) only when you need a
  specific GPU feature Colab doesn't expose (e.g. ncu without restrictions).
- Workloads: vector add, naive matmul, tiled matmul w/ shared memory, reduction.
- Deliverable: `section_1_cuda/README.md` with throughput numbers + a paragraph
  on "why tiled matmul beats naive — memory bandwidth is the actual constraint."

## Section 2 — cuBLAS, build & benchmark (week 2, ~$2)

- Compile a custom GEMM kernel; benchmark against cuBLAS `cublasSgemm` and
  `cublasGemmEx` with tensor cores (TF32, FP16).
- Plot: GFLOPS vs matrix size, for your kernel / cuBLAS-FP32 / cuBLAS-TF32 / cuBLAS-FP16.
- Discussion: tensor cores require shape alignment (multiples of 8/16); show what
  happens when you violate it.
- Same hardware as §1 (Colab T4 has tensor cores).

## Section 3 — Nsight Systems & Nsight Compute (week 2–3, ~$3)

This is one of the highest-signal sections for ML-infra recruiters.

- **Nsight Systems** (`nsys`) — timeline view of a §2 workload. Identify CPU↔GPU
  sync gaps, kernel launch overhead, host→device transfer dominance.
- **Nsight Compute** (`ncu`) — per-kernel deep dive on the §1 tiled matmul.
  Show: occupancy, memory throughput, warp stall reasons, SM utilization.
- Repeat the same workload at 3 batch sizes; show how the bottleneck shifts.
- Needs g4dn.xlarge spot (Colab restricts `ncu`). Budget: 2 hrs × $0.16 = $0.32.
- Deliverable: blog post #1, "How to read an Nsight timeline" — annotated screenshots.

## Section 4 — Single-node multi-GPU NCCL (week 3, ~$15)

- Launch one **g5.12xlarge spot** (4× A10G, NVLink). Spot ~$2–3/hr.
- Run `nccl-tests` (`all_reduce_perf`, `all_gather_perf`) sweeping message sizes 1KB → 1GB.
- Establish a baseline bandwidth curve. NVLink should give ~300 GB/s peak intra-node.
- Repeat on a p3.8xlarge (V100, NVLink2) if quota permits — different topology, different curve.
- Deliverable: bandwidth-vs-message-size plot, plus a `nvidia-smi topo -m` dump
  explained line-by-line.

## Section 5 — Multi-node NCCL over EFA (week 4–5, ~$60) — the centerpiece

This is the section that justifies the whole project. Plan it carefully.

**Cheap path first (budget ~$15):**
- 2× g5.8xlarge spot (each: 1× A10G, 100 Gbps EFA). ~$1.20/hr spot × 2 nodes × 4 hrs = ~$10.
- Place both in the same Cluster Placement Group, same AZ.
- Install EFA driver + libfabric + aws-ofi-nccl plugin.
- Run `nccl-tests all_reduce_perf` across nodes. Compare with `NCCL_PROTO=Simple`,
  `LL`, `LL128`; toggle `NCCL_NET=Socket` vs default (EFA via libfabric).
- Plot: bandwidth vs message size, EFA on vs off (TCP fallback).

**Splurge run (budget ~$30):**
- 2× p4d.24xlarge spot (each: 8× A100, 400 Gbps EFA = 4× 100Gbps NICs).
  Spot ~$10–12/hr per node × 2 × 1 hr = ~$25. **Set alarm for 60 min.**
- Same `nccl-tests` sweep. Expect ~300–380 GB/s bus bandwidth on large messages.
- Capture `NCCL_DEBUG=INFO` log — show the ring/tree topology NCCL chose, the
  per-NIC channels, GDR (GPUDirect RDMA) confirmation.

**Deliverable:** blog post #2, "What does EFA actually do for NCCL?" — with the
TCP-vs-EFA bandwidth plot as the hero chart. This is the recruiter-magnet post.

## Section 6 — AWS ParallelCluster + Slurm (week 5–6, ~$20)

- Use ParallelCluster v3 to declaratively define a Slurm cluster:
  head node t3.medium (cheap), compute queue of g5.8xlarge spot, EFA-enabled,
  scale-down idle = 5 min.
- `sbatch` the §5 nccl-tests workload. Same numbers, but now reproducible by `sbatch`.
- **Cost trap:** the head node and FSx for Lustre (if you enable it) run 24/7.
  Use EBS gp3 instead of FSx for this scale. Destroy cluster between sessions
  (`pcluster delete-cluster`) — the config is in git, you can recreate in 10 min.

## Section 7 — EKS + NVIDIA GPU Operator (week 6–7, ~$20)

- Spin up EKS cluster with one g4dn.xlarge spot node group.
- Install NVIDIA GPU Operator via Helm; verify it autodetects, installs drivers,
  exposes `nvidia.com/gpu` as a schedulable resource.
- Deploy a CUDA pod, then a small NCCL test pod.
- **Cost trap:** EKS control plane = $0.10/hr = $73/month even with zero nodes.
  Destroy cluster (`eksctl delete cluster`) at end of every session.
- Compare ergonomics with §6 Slurm. Write up tradeoffs (blog post #3).

## Section 8 — Distributed training workloads (week 7–8, ~$40)

- On the §6 ParallelCluster, run PyTorch DDP training of a small model
  (ResNet-50 on synthetic data) across 2× g5.8xlarge.
- Then FSDP with a toy transformer (~100M params) to exercise param/grad sharding.
- Profile end-to-end with `torch.profiler` + Nsight Systems on rank 0.
- Hero chart: scaling efficiency (samples/sec) at 1 GPU / 1 node × 4 GPU / 2 nodes × 8 GPU.
- Blog post #4: "Where the time actually goes in distributed training."

## Section 9 — Cross-cloud comparison (stretch, budget-dependent)

Only if >$40 of budget remains. Pick **one**:

- **Lambda Labs** — rent 2× A100 or H100 nodes hourly, repeat §5's nccl-tests sweep,
  compare with AWS EFA numbers.
- **GCP A3** (H100 + 3.2Tbps GPUDirect-TCPXO) — same comparison.

Blog post #5: "AWS EFA vs <other> for NCCL — what the numbers look like."

---

## Working agreements for me (Claude) on this project

- **Always show projected cost before launching anything billable.** Format:
  `instance × hours × $/hr = $X`. If I'm wrong about the rate, the user can catch it.
- **Never run `terraform apply`, `pcluster create-cluster`, `eksctl create`, or
  `aws ec2 run-instances` without explicit confirmation in the same turn.** Plan first.
- **Tag everything** with `Project=Cloud-GPU,Section=N` so `audit.sh` and
  `destroy-all.sh` work.
- **Default to spot, single-AZ, cluster placement group** for any multi-node work.
- **Korean working hours = US-east night** → spot prices in `us-east-1` are often
  better for the user's daytime. Worth checking `aws ec2 describe-spot-price-history`
  before committing a region.
- **Don't reach for fancy tools.** The user is learning the stack — prefer raw
  `nccl-tests`, raw `nsys` CLI, raw `sbatch` over wrapper frameworks.
- **Every section produces a `README.md` and one plot.** That is the unit of done.
- For each cloud resource I create, immediately add it to `scripts/destroy-all.sh`
  before moving on. No orphans.

## Open questions to resolve as we go

- p4d.24xlarge spot availability in `ap-northeast-2` is historically thin. If
  quota lands in Seoul but spot capacity doesn't exist, fall back to us-east-1
  for §5 splurge run. Latency from Korea is ~180ms — fine for SSH, irrelevant
  for the actual NCCL benchmark (intra-AZ).
- p5 (H100) is the more recruiter-impressive instance but ~3× the spot price.
  Skip unless §9 budget allows.
- Whether to publish a Docker image with all the EFA + NCCL + aws-ofi-nccl bits
  baked in. Probably yes by §5 — saves 20 min of setup per node launch.
