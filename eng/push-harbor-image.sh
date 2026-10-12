#!/usr/bin/env bash
set -euo pipefail
: "${HARBOR_REGISTRY:?Harbor 주소가 필요합니다}"
: "${HARBOR_PROJECT:?Harbor 프로젝트 이름이 필요합니다}"
: "${HARBOR_USER:?Harbor Robot 계정이 필요합니다}"
: "${HARBOR_PASSWORD:?Harbor Robot 비밀값이 필요합니다}"
: "${CI_COMMIT_SHA:?고정 커밋 태그가 필요합니다}"
: "${CI_PROJECT_DIR:?CI 작업 폴더가 필요합니다}"
: "${CI_JOB_ID:?CI 작업 번호가 필요합니다}"
[[ "$HARBOR_REGISTRY" != *://* && "$HARBOR_REGISTRY" != */* ]] || { echo 'Harbor 주소는 https:// 없이 호스트[:포트]만 지정하세요.' >&2; exit 1; }
image="${HARBOR_REGISTRY}/${HARBOR_PROJECT}/signal-forge:${CI_COMMIT_SHA}"
export DOCKER_CONFIG="${CI_PROJECT_DIR}/.ci-docker/${CI_JOB_ID}"
mkdir -p "$DOCKER_CONFIG"
chmod 700 "$DOCKER_CONFIG"
trap 'docker logout "$HARBOR_REGISTRY" >/dev/null 2>&1 || true' EXIT
printf '%s' "$HARBOR_PASSWORD" | docker login "$HARBOR_REGISTRY" --username "$HARBOR_USER" --password-stdin
docker build --target final --tag "$image" .
docker push "$image"
echo "Harbor 이미지 업로드 완료: $image"
