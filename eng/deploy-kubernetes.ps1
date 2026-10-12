$ErrorActionPreference = 'Stop'
foreach ($name in @('KUBECONFIG', 'HARBOR_REGISTRY', 'HARBOR_PROJECT', 'CI_COMMIT_SHA')) {
    if (-not [Environment]::GetEnvironmentVariable($name)) { throw "CI 변수 $name 이 필요합니다." }
}
$namespace = if ($env:K8S_NAMESPACE) { $env:K8S_NAMESPACE } else { 'signal-forge' }
if ($namespace -notmatch '^[a-z0-9][a-z0-9-]*$') { throw '배포 네임스페이스를 확인하세요.' }
$image = "$env:HARBOR_REGISTRY/$env:HARBOR_PROJECT/signal-forge:$env:CI_COMMIT_SHA"
& kubectl -n $namespace get secret rti-license harbor-pull | Out-Null
if ($LASTEXITCODE -ne 0) { throw '라이선스와 이미지 Pull Secret을 먼저 준비하세요.' }
& kubectl -n $namespace set image deployment/signal-forge "signal-forge=$image"
if ($LASTEXITCODE -ne 0) { throw 'Deployment 이미지 갱신에 실패했습니다.' }
& kubectl -n $namespace rollout status deployment/signal-forge --timeout=180s
if ($LASTEXITCODE -ne 0) { throw 'Deployment가 준비되지 않았습니다.' }
