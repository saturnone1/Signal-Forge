#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
IMAGE_ARCHIVE="${1:?반입한 이미지 tar 또는 tar.gz 경로를 지정하세요}"
IMAGE_REFERENCE="${2:?반입 이미지의 실제 전체 이미지 이름과 태그를 지정하세요}"
[[ "$IMAGE_REFERENCE" =~ ^[a-zA-Z0-9._:/@-]+$ && "$IMAGE_REFERENCE" != *REPLACE_WITH_COMMIT_SHA* ]] || { echo '실제 이미지 이름과 태그가 필요합니다.' >&2; exit 1; }

if [[ ! -f "${IMAGE_ARCHIVE}" ]]; then
  echo "Image archive not found: ${IMAGE_ARCHIVE}" >&2
  exit 1
fi
command -v kubectl >/dev/null || { echo "kubectl is required" >&2; exit 1; }

if command -v k3s >/dev/null; then
  sudo k3s ctr images import "${IMAGE_ARCHIVE}"
elif command -v ctr >/dev/null; then
  sudo ctr -n k8s.io images import "${IMAGE_ARCHIVE}"
elif command -v docker >/dev/null; then
  docker load -i "${IMAGE_ARCHIVE}"
else
  echo "One of k3s, ctr, or docker is required to import the image" >&2
  exit 1
fi

# 최초 namespace와 Secret은 설치 전에 준비한다. 라이선스는 이미지나 소스에서 복사하지 않는다.
kubectl -n signal-forge get secret rti-license harbor-pull >/dev/null
sed "s|harbor.mits3.internal/mits3/signal-forge:REPLACE_WITH_COMMIT_SHA|${IMAGE_REFERENCE}|g" "${SCRIPT_DIR}/signal-forge.yaml" | kubectl apply -f -
kubectl -n signal-forge rollout status deployment/signal-forge --timeout=180s
kubectl -n signal-forge get pod -o wide

NODE_NAME="$(kubectl -n signal-forge get pod -l app.kubernetes.io/name=signal-forge -o jsonpath='{.items[0].spec.nodeName}')"
NODE_IP="$(kubectl get node "${NODE_NAME}" -o jsonpath='{.status.addresses[?(@.type=="InternalIP")].address}')"
echo "Signal Forge: http://${NODE_IP}:5226"
