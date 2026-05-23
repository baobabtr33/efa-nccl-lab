#!/usr/bin/env bash
# destroy-all.sh — nuke every resource tagged Project=Cloud-GPU across audited regions.
#
# Order matters: instances first (releases volume attachments and EIP associations),
# then volumes, EIPs, NAT GWs, EKS clusters, FSx, load balancers, security groups, VPCs.
#
# Requires interactive confirmation. Pass --yes to skip (use only from CI).
#
# This script is intentionally NOT comprehensive — it targets resources tagged
# Project=Cloud-GPU. Untagged resources are listed by audit.sh; you must remove
# those manually so an unrelated workload in your account is never touched.

set -uo pipefail

REGIONS=("ap-northeast-2" "us-east-1" "us-west-2")
TAG_KEY="Project"
TAG_VALUE="Cloud-GPU"

ASSUME_YES=0
[[ "${1:-}" == "--yes" ]] && ASSUME_YES=1

bold() { printf "\033[1m%s\033[0m\n" "$*"; }
warn() { printf "\033[1;33m%s\033[0m\n" "$*"; }
err()  { printf "\033[1;31m%s\033[0m\n" "$*" >&2; }

aws sts get-caller-identity --output table >/dev/null 2>&1 || {
  err "aws CLI not configured."; exit 1;
}

account=$(aws sts get-caller-identity --query Account --output text)
bold "About to destroy ALL resources tagged ${TAG_KEY}=${TAG_VALUE} in account ${account}"
bold "Regions: ${REGIONS[*]}"
warn "This is irreversible. Snapshots, EBS data, logs — all gone."

if [[ $ASSUME_YES -ne 1 ]]; then
  read -r -p "Type the account id (${account}) to confirm: " typed
  if [[ "$typed" != "$account" ]]; then
    err "Mismatch. Aborting."
    exit 1
  fi
fi

wait_for() {
  # wait_for <command-that-returns-empty-when-done> <description>
  local cmd="$1" desc="$2" tries=0
  while [[ -n "$(eval "$cmd")" ]]; do
    tries=$((tries+1))
    if (( tries > 60 )); then
      warn "Timed out waiting for: $desc"; return 1
    fi
    sleep 10
  done
}

for region in "${REGIONS[@]}"; do
  bold ""
  bold "===== Region: ${region} ====="

  # --- 1. Terminate EC2 instances ---
  bold "-- Terminating EC2 instances --"
  ids=$(aws ec2 describe-instances --region "$region" \
    --filters "Name=tag:${TAG_KEY},Values=${TAG_VALUE}" \
              "Name=instance-state-name,Values=pending,running,stopping,stopped" \
    --query 'Reservations[].Instances[].InstanceId' --output text 2>/dev/null)
  if [[ -n "$ids" ]]; then
    echo "  terminating: $ids"
    aws ec2 terminate-instances --region "$region" --instance-ids $ids >/dev/null
    wait_for "aws ec2 describe-instances --region $region \
      --filters Name=tag:${TAG_KEY},Values=${TAG_VALUE} Name=instance-state-name,Values=pending,running,stopping \
      --query 'Reservations[].Instances[].InstanceId' --output text" "instance termination"
  else
    echo "  (none)"
  fi

  # --- 2. Delete EBS volumes ---
  bold "-- Deleting EBS volumes --"
  vols=$(aws ec2 describe-volumes --region "$region" \
    --filters "Name=tag:${TAG_KEY},Values=${TAG_VALUE}" "Name=status,Values=available" \
    --query 'Volumes[].VolumeId' --output text 2>/dev/null)
  for v in $vols; do echo "  deleting $v"; aws ec2 delete-volume --region "$region" --volume-id "$v" >/dev/null || warn "  failed $v"; done
  [[ -z "$vols" ]] && echo "  (none)"

  # --- 3. Release Elastic IPs ---
  bold "-- Releasing Elastic IPs --"
  allocs=$(aws ec2 describe-addresses --region "$region" \
    --filters "Name=tag:${TAG_KEY},Values=${TAG_VALUE}" \
    --query 'Addresses[].AllocationId' --output text 2>/dev/null)
  for a in $allocs; do echo "  releasing $a"; aws ec2 release-address --region "$region" --allocation-id "$a" || warn "  failed $a"; done
  [[ -z "$allocs" ]] && echo "  (none)"

  # --- 4. Delete NAT Gateways ---
  bold "-- Deleting NAT Gateways --"
  gws=$(aws ec2 describe-nat-gateways --region "$region" \
    --filter "Name=tag:${TAG_KEY},Values=${TAG_VALUE}" "Name=state,Values=pending,available" \
    --query 'NatGateways[].NatGatewayId' --output text 2>/dev/null)
  for g in $gws; do echo "  deleting $g"; aws ec2 delete-nat-gateway --region "$region" --nat-gateway-id "$g" >/dev/null || warn "  failed $g"; done
  [[ -z "$gws" ]] && echo "  (none)"

  # --- 5. Delete EKS clusters (and their managed node groups) ---
  bold "-- Deleting EKS clusters --"
  clusters=$(aws eks list-clusters --region "$region" --query 'clusters[]' --output text 2>/dev/null)
  for c in $clusters; do
    tags=$(aws eks describe-cluster --region "$region" --name "$c" --query 'cluster.tags' --output json 2>/dev/null)
    if [[ "$tags" == *"\"${TAG_KEY}\""*"\"${TAG_VALUE}\""* ]]; then
      echo "  cluster $c is tagged — deleting node groups first"
      ngs=$(aws eks list-nodegroups --region "$region" --cluster-name "$c" --query 'nodegroups[]' --output text)
      for ng in $ngs; do
        echo "    deleting nodegroup $ng"
        aws eks delete-nodegroup --region "$region" --cluster-name "$c" --nodegroup-name "$ng" >/dev/null
      done
      for ng in $ngs; do
        wait_for "aws eks list-nodegroups --region $region --cluster-name $c --query 'nodegroups[?@==\`$ng\`]' --output text" "nodegroup $ng"
      done
      echo "  deleting cluster $c"
      aws eks delete-cluster --region "$region" --name "$c" >/dev/null
    fi
  done
  [[ -z "$clusters" ]] && echo "  (no EKS clusters)"

  # --- 6. Delete FSx file systems ---
  bold "-- Deleting FSx file systems --"
  fsids=$(aws fsx describe-file-systems --region "$region" \
    --query "FileSystems[?Tags[?Key=='${TAG_KEY}' && Value=='${TAG_VALUE}']].FileSystemId" --output text 2>/dev/null)
  for f in $fsids; do echo "  deleting $f"; aws fsx delete-file-system --region "$region" --file-system-id "$f" >/dev/null || warn "  failed $f"; done
  [[ -z "$fsids" ]] && echo "  (none)"

  # --- 7. Delete tagged security groups (run last; depends on instances being gone) ---
  bold "-- Deleting security groups --"
  sgs=$(aws ec2 describe-security-groups --region "$region" \
    --filters "Name=tag:${TAG_KEY},Values=${TAG_VALUE}" \
    --query 'SecurityGroups[?GroupName!=`default`].GroupId' --output text 2>/dev/null)
  for s in $sgs; do echo "  deleting $s"; aws ec2 delete-security-group --region "$region" --group-id "$s" 2>/dev/null || warn "  $s still has dependencies"; done
  [[ -z "$sgs" ]] && echo "  (none)"
done

bold ""
bold "Done. Re-run scripts/audit.sh to confirm nothing remains."
warn "Note: this script does NOT delete VPCs, subnets, IGWs, or route tables."
warn "If you provisioned those via Terraform, run 'terraform destroy' in infra/."
warn "If you provisioned a ParallelCluster, run 'pcluster delete-cluster -n <name> -r <region>'."
