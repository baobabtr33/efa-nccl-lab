#!/usr/bin/env bash
# audit.sh — list every billable AWS resource this project might have left running.
#
# Run this at the end of every work session. If anything appears, decide whether
# it's intentional (e.g. ParallelCluster head node you'll use tomorrow) or stop it.
#
# Requires: aws CLI v2, jq. Reads default credentials.

set -uo pipefail

REGIONS=("ap-northeast-2" "us-east-1" "us-west-2")
TAG_KEY="Project"
TAG_VALUE="Cloud-GPU"

bold() { printf "\033[1m%s\033[0m\n" "$*"; }
dim()  { printf "\033[2m%s\033[0m\n" "$*"; }

found_any=0
note_found() { found_any=1; }

bold "== AWS identity =="
aws sts get-caller-identity --output table 2>/dev/null || {
  echo "ERROR: aws CLI not configured. Run 'aws configure' first." >&2
  exit 1
}

for region in "${REGIONS[@]}"; do
  bold ""
  bold "===== Region: ${region} ====="

  # --- EC2 instances tagged Project=Cloud-GPU (running or stopped) ---
  dim "-- EC2 instances tagged ${TAG_KEY}=${TAG_VALUE} --"
  out=$(aws ec2 describe-instances --region "$region" \
    --filters "Name=tag:${TAG_KEY},Values=${TAG_VALUE}" \
              "Name=instance-state-name,Values=pending,running,stopping,stopped" \
    --query 'Reservations[].Instances[].[InstanceId,InstanceType,State.Name,LaunchTime,Tags[?Key==`Section`]|[0].Value]' \
    --output table 2>/dev/null)
  if [[ -n "$out" && "$out" != *"None"* ]]; then echo "$out"; note_found; else echo "  (none)"; fi

  # --- Untagged GPU instances safety net (catches anything launched outside the tagging convention) ---
  dim "-- Untagged GPU instances (safety net: p*, g*) --"
  out=$(aws ec2 describe-instances --region "$region" \
    --filters "Name=instance-state-name,Values=pending,running" \
    --query 'Reservations[].Instances[?(starts_with(InstanceType,`p`)||starts_with(InstanceType,`g`))&&!(Tags[?Key==`'"${TAG_KEY}"'`])].[InstanceId,InstanceType,LaunchTime]' \
    --output table 2>/dev/null)
  if [[ -n "$out" && "$out" != *"None"* ]]; then echo "$out"; note_found; else echo "  (none)"; fi

  # --- EBS volumes ---
  dim "-- EBS volumes tagged ${TAG_KEY}=${TAG_VALUE} (charged whether attached or not) --"
  out=$(aws ec2 describe-volumes --region "$region" \
    --filters "Name=tag:${TAG_KEY},Values=${TAG_VALUE}" \
    --query 'Volumes[].[VolumeId,Size,State,VolumeType,CreateTime]' \
    --output table 2>/dev/null)
  if [[ -n "$out" && "$out" != *"None"* ]]; then echo "$out"; note_found; else echo "  (none)"; fi

  # --- Unattached EBS volumes (safety net — any project) ---
  dim "-- Unattached EBS volumes (any project — still costing money) --"
  out=$(aws ec2 describe-volumes --region "$region" \
    --filters "Name=status,Values=available" \
    --query 'Volumes[].[VolumeId,Size,VolumeType,CreateTime]' \
    --output table 2>/dev/null)
  if [[ -n "$out" && "$out" != *"None"* ]]; then echo "$out"; note_found; else echo "  (none)"; fi

  # --- Elastic IPs (charged when unassociated) ---
  dim "-- Elastic IPs (unassociated = \$0.005/hr each) --"
  out=$(aws ec2 describe-addresses --region "$region" \
    --query 'Addresses[?!InstanceId].[PublicIp,AllocationId,Tags[?Key==`Project`]|[0].Value]' \
    --output table 2>/dev/null)
  if [[ -n "$out" && "$out" != *"None"* ]]; then echo "$out"; note_found; else echo "  (none)"; fi

  # --- NAT Gateways (~\$0.045/hr each — silent killer) ---
  dim "-- NAT Gateways (~\$32/month each, just for existing) --"
  out=$(aws ec2 describe-nat-gateways --region "$region" \
    --filter "Name=state,Values=pending,available" \
    --query 'NatGateways[].[NatGatewayId,State,SubnetId,CreateTime]' \
    --output table 2>/dev/null)
  if [[ -n "$out" && "$out" != *"None"* ]]; then echo "$out"; note_found; else echo "  (none)"; fi

  # --- EKS clusters (\$0.10/hr control plane regardless of nodes) ---
  dim "-- EKS clusters (\$0.10/hr = \$73/month each) --"
  clusters=$(aws eks list-clusters --region "$region" --query 'clusters[]' --output text 2>/dev/null)
  if [[ -n "$clusters" ]]; then
    for c in $clusters; do echo "  $c"; done
    note_found
  else
    echo "  (none)"
  fi

  # --- FSx for Lustre (charged even when no I/O) ---
  dim "-- FSx file systems --"
  out=$(aws fsx describe-file-systems --region "$region" \
    --query 'FileSystems[].[FileSystemId,FileSystemType,StorageCapacity,Lifecycle]' \
    --output table 2>/dev/null)
  if [[ -n "$out" && "$out" != *"None"* ]]; then echo "$out"; note_found; else echo "  (none)"; fi

  # --- Load balancers ---
  dim "-- Load balancers (ALB/NLB) --"
  out=$(aws elbv2 describe-load-balancers --region "$region" \
    --query 'LoadBalancers[].[LoadBalancerName,Type,State.Code,CreatedTime]' \
    --output table 2>/dev/null)
  if [[ -n "$out" && "$out" != *"None"* ]]; then echo "$out"; note_found; else echo "  (none)"; fi

  # --- ParallelCluster clusters ---
  if command -v pcluster >/dev/null 2>&1; then
    dim "-- ParallelCluster clusters --"
    out=$(pcluster list-clusters --region "$region" 2>/dev/null | jq -r '.clusters[] | "\(.clusterName)\t\(.clusterStatus)"' 2>/dev/null)
    if [[ -n "$out" ]]; then echo "$out"; note_found; else echo "  (none)"; fi
  fi
done

bold ""
if [[ $found_any -eq 0 ]]; then
  bold "Clean. No project resources found in any audited region."
else
  bold "Resources above are still billable. Decide: keep, stop, or destroy-all."
fi
