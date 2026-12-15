#!/usr/bin/env bash
# AWS-TRK1.01 teardown. Terraform shows the plan and asks before deleting anything.
# Lambda functions in a VPC leave network interfaces that AWS releases on its own schedule:
# the subnet/VPC deletion can wait up to ~20-40 minutes. That is normal; let it finish.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
terraform -chdir="$HERE/../terraform" destroy
echo "Done. If you turned on enable_vpc_block_public_access or enable_bedrock_invocation_logging, confirm they are"
echo "back to how you want them: VPC console > Settings > Block public access, and Bedrock console > Settings."
