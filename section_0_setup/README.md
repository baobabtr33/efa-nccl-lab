# Section 0 — Setup & cost guardrails

**Goal:** make it impossible to accidentally burn the project budget. Submit
quota requests on day 1 because they are the 1–3 week critical-path blocker.

**Cost target:** $0 (no GPU launched in this section).

**Done when:**
- [ ] Root account locked behind MFA, IAM admin user created, never use root again.
- [ ] AWS Budgets configured: $50 / $100 / $150 alerts + $20/day spike alarm.
- [ ] All quota requests submitted in both `ap-northeast-2` and `us-east-1`.
- [ ] `scripts/audit.sh` runs and returns clean.
- [ ] `scripts/destroy-all.sh` exists, tested in dry-read mode.
- [ ] Tagging convention documented and respected by every later section.

---

## 1. Account hardening (30 min, one-time)

1. Sign in as root. Enable a hardware or virtual MFA device. Sign out of root.
2. Create IAM user `dev-admin` with `AdministratorAccess` policy + console + access keys.
3. `aws configure` on your Mac with the new access keys. Default region: `ap-northeast-2`.
4. Verify: `aws sts get-caller-identity` should show the IAM user ARN, not the root ARN.
5. Optional but recommended: install [aws-vault](https://github.com/99designs/aws-vault)
   so the access keys live in the macOS keychain, not `~/.aws/credentials`.

## 2. AWS Budgets (15 min, one-time)

Console → Billing → Budgets → Create budget → Cost budget.

| Budget name | Threshold | Period | Notification |
|---|---|---|---|
| `cloudgpu-50` | $50 actual | monthly | email at 80% + 100% |
| `cloudgpu-100` | $100 actual | monthly | email at 100% |
| `cloudgpu-150` | $150 actual | monthly | email at 100% (this is your "stop everything" line) |
| `cloudgpu-spike` | $20 actual | daily | email at 100% (catches a forgotten p4d overnight) |

Notifications go to a verified SNS topic or directly to your email. The daily
spike alarm is the most important one — it catches a forgotten instance within
24 hours instead of 30 days.

## 3. Tagging convention (non-negotiable)

Every resource this project creates must carry both tags:

```
Project = Cloud-GPU
Section = N           # 0, 1, 2, ..., 9
```

If launching via the EC2 console, set them in the "Tags" step. If launching via
CLI, use `--tag-specifications`. If launching via CloudFormation / Terraform /
ParallelCluster, put them in the template's `Tags` block.

`scripts/audit.sh` and `scripts/destroy-all.sh` find resources by these tags.
Untagged resources are invisible to the destroy script — they will quietly
burn money. There is a safety-net check in `audit.sh` that flags untagged
GPU instances (any type starting with `p` or `g`), but don't rely on it.

## 4. Quota requests — submit on day 1

Open AWS console → Service Quotas → EC2. For each row below, submit a request
in **both** `ap-northeast-2` (Seoul) and `us-east-1` (N. Virginia). Doing both
in parallel avoids being blocked if one region drags its feet.

| Quota name | Target value | Why | Region(s) | Wait |
|---|---|---|---|---|
| Running On-Demand G and VT instances | 64 vCPU | g5.8xlarge × 2 (32 vCPU each) for Section 5 cheap path | both | hours–days |
| All G and VT Spot Instance Requests | 128 vCPU | spot version of the above, with headroom | both | hours–days |
| Running On-Demand P instances | 96 vCPU | p4d.24xlarge has 96 vCPU — for Section 5 splurge run | both | days–weeks |
| All P Spot Instance Requests | 192 vCPU | 2× p4d on spot for the splurge benchmark | both | days–weeks |
| EC2-VPC Elastic IPs | 10 | default is 5; ParallelCluster + EKS chew through these | both | minutes |

**Justification template** (paste into the request form's "Use case description"):

> I am a graduate student running a personal project to benchmark NCCL collective
> communication performance over AWS Elastic Fabric Adapter, comparing bandwidth
> across different instance families. The benchmark workloads (nccl-tests) run
> for under one hour at a time on spot capacity, with hard shutdown timers and
> billing alarms in place. Public results will be published on GitHub.
> Estimated total spend across all requested capacity is under $200.

**Expected timelines (anecdotal, not SLAs):**
- G/VT quota requests: usually approved within hours, sometimes auto-approved.
- P quota requests in `us-east-1`: typically 2–5 business days.
- P quota requests in `ap-northeast-2`: historically slower, 5–15 business days.
  Capacity in Seoul can also be tight even after the quota is approved — have
  `us-east-1` ready as the fallback for the Section 5 splurge run.

While you wait, do Sections 1–3 on Colab — they need no AWS quota.

## 5. Validation

Before declaring Section 0 done, run:

```bash
./scripts/audit.sh
```

It should print "Clean. No project resources found." in every audited region.
If it doesn't, investigate before launching anything new.

## 6. End-of-session ritual

Every time you stop working for the day:

```bash
./scripts/audit.sh                  # what's still running?
./scripts/destroy-all.sh            # if it should not be running, kill it
```

This is the single discipline that keeps the budget bounded. The most common
way personal cloud projects blow through their budget is not a runaway script —
it's forgetting one stopped EBS volume or one NAT Gateway over a long weekend.
