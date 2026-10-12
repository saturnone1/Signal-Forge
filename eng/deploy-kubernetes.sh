#!/usr/bin/env bash
set -euo pipefail
: "${KUBECONFIG:?배포 권한이 제한된 kubeconfig 파일 변수가 필요합니다}"
: "${HARBOR_REGISTRY:?Harbor 주소가 필요합니다}"
: "${HARBOR_PROJECT:?Harbor 프로젝트 이름이 필요합니다}"
: "${CI_COMMIT_SHA:?고정 이미지 태그가 필요합니다}"
namespace="${K8S_NAMESPACE:-signal-forge}"
image="${HARBOR_REGISTRY}/${HARBOR_PROJECT}/signal-forge:${CI_COMMIT_SHA}"
# 최초 설치의 PVC·Secret·Deployment는 운영자가 준비한다. 기존 배포의 이미지밖에 변경하지 않는다.
kubectl -n "$namespace" get secret rti-license harbor-pull >/dev/null
kubectl -n "$namespace" set image deployment/signal-forge "signal-forge=$image"
kubectl -n "$namespace" rollout status deployment/signal-forge --timeout=180s
