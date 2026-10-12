$ErrorActionPreference = 'Stop'
foreach ($name in @('HARBOR_REGISTRY', 'HARBOR_PROJECT', 'HARBOR_USER', 'HARBOR_PASSWORD', 'CI_COMMIT_SHA', 'CI_PROJECT_DIR', 'CI_JOB_ID')) {
    if (-not [Environment]::GetEnvironmentVariable($name)) { throw "CI 변수 $name 이 필요합니다." }
}
if ($env:HARBOR_REGISTRY -match '://|/' -or $env:CI_COMMIT_SHA -notmatch '^[a-fA-F0-9]{40,64}$' -or $env:CI_JOB_ID -notmatch '^\d+$') {
    throw 'Harbor 호스트·커밋 태그·작업 번호 형식을 확인하세요.'
}
$image = "$env:HARBOR_REGISTRY/$env:HARBOR_PROJECT/signal-forge:$env:CI_COMMIT_SHA"
& docker build --target final --tag $image .
if ($LASTEXITCODE -ne 0) { throw 'Linux 컨테이너 이미지 빌드에 실패했습니다.' }
if ($env:HARBOR_PUBLISH_BACKEND -eq 'Kubernetes') {
    & (Join-Path $PSScriptRoot 'publish-image-with-kubernetes.ps1') -Image $image
    return
}
# 운영 Docker 엔진에는 조직 CA를 사전에 준비한다. 인증서 검증을 비활성화하지 않는다.
$env:DOCKER_CONFIG = Join-Path $env:CI_PROJECT_DIR ".ci-docker/$env:CI_JOB_ID"
New-Item -ItemType Directory -Path $env:DOCKER_CONFIG -Force | Out-Null
try {
    $env:HARBOR_PASSWORD | & docker login $env:HARBOR_REGISTRY --username $env:HARBOR_USER --password-stdin
    if ($LASTEXITCODE -ne 0) { throw 'Harbor 인증에 실패했습니다. 인증서 신뢰와 Robot 권한을 확인하세요.' }
    & docker push $image
    if ($LASTEXITCODE -ne 0) { throw 'Harbor 업로드에 실패했습니다.' }
} finally {
    & docker logout $env:HARBOR_REGISTRY | Out-Null
}
Write-Host "Harbor 이미지 업로드 완료: $image"
