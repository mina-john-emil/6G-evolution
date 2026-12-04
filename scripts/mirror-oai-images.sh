#!/usr/bin/env bash
set -euo pipefail
REGION=${REGION:-us-east-1}
ACCT=$(aws sts get-caller-identity --query Account --output text)
REG=$ACCT.dkr.ecr.$REGION.amazonaws.com
CT=${CT:-podman}
aws ecr get-login-password --region $REGION | $CT login --username AWS --password-stdin $REG
for img in oai-gnb oai-nr-cuup oai-nr-ue; do
  if aws ecr describe-images --repository-name $img --image-ids imageTag=v1 --region $REGION >/dev/null 2>&1; then
    echo "$img:v1 موجودة"; continue
  fi
  aws ecr create-repository --repository-name $img --region $REGION >/dev/null 2>&1 || true
  $CT pull docker.io/oaisoftwarealliance/$img:develop
  $CT tag  docker.io/oaisoftwarealliance/$img:develop $REG/$img:v1
  $CT push $REG/$img:v1
done
