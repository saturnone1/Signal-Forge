[CmdletBinding()]
param([Parameter(Mandatory)][string]$Image)
$ErrorActionPreference = 'Stop'
foreach ($name in @('HARBOR_USER', 'HARBOR_PASSWORD', 'CI_PROJECT_DIR', 'CI_JOB_ID', 'HARBOR_CA_CERT')) {
    if (-not [Environment]::GetEnvironmentVariable($name)) { throw "CI 변수 $name 이 필요합니다." }
}
if ($env:CI_JOB_ID -notmatch '^\d+$' -or $Image -notmatch '^[A-Za-z0-9._:/-]+$') { throw '이미지 또는 작업 번호 형식이 잘못되었습니다.' }
$namespace = if ($env:K8S_BUILD_NAMESPACE) { $env:K8S_BUILD_NAMESPACE } else { 'mits3-ci' }
$context = if ($env:KUBE_CONTEXT) { $env:KUBE_CONTEXT } else { 'docker-desktop' }
$name = 'signal-forge-publish-' + $env:CI_JOB_ID
$scratch = Join-Path $env:CI_PROJECT_DIR "artifacts/oci-publish-$env:CI_JOB_ID"
New-Item -ItemType Directory -Path $scratch -Force | Out-Null
$archive = Join-Path $scratch 'image.tar'
& docker save -o $archive $Image
if ($LASTEXITCODE -ne 0) { throw '이미지 보관 파일 생성에 실패했습니다.' }
$harborNamespace = if ($env:HARBOR_NAMESPACE) { $env:HARBOR_NAMESPACE } else { 'mits3-ci' }
$registryIp = & kubectl --context $context -n $harborNamespace get service harbor -o 'jsonpath={.spec.clusterIP}'
if ($LASTEXITCODE -ne 0 -or $registryIp -notmatch '^\d+\.\d+\.\d+\.\d+$') { throw '검증용 Harbor 서비스 주소를 확인할 수 없습니다.' }
$auth = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("${env:HARBOR_USER}:${env:HARBOR_PASSWORD}"))
$dockerConfig = @{ auths = @{ $env:HARBOR_REGISTRY = @{ auth = $auth } } } | ConvertTo-Json -Depth 6 -Compress
$ca = [IO.File]::ReadAllText((Resolve-Path -LiteralPath $env:HARBOR_CA_CERT).Path)
$secret = @{
    apiVersion = 'v1'; kind = 'Secret'; metadata = @{ name = $name; namespace = $namespace }
    type = 'Opaque'; stringData = @{ 'config.json' = $dockerConfig; 'ca.crt' = $ca }
}
$pod = @{
    apiVersion = 'v1'; kind = 'Pod'; metadata = @{ name = $name; namespace = $namespace; labels = @{ 'app.kubernetes.io/part-of' = 'signal-forge-ci-test' } }
    spec = @{
        restartPolicy = 'Never'; automountServiceAccountToken = $false
        hostAliases = @(@{ ip = $registryIp; hostnames = @($env:HARBOR_REGISTRY) })
        securityContext = @{ runAsUser = 1000; runAsGroup = 1000; fsGroup = 1000 }
        containers = @(@{
            name = 'publisher'; image = 'quay.io/skopeo/stable@sha256:8342e1e8d7b12d0bd3bf53ce8f4fde7ed876277aa8e4345f53937a505309e6b5'
            command = @('sh', '-c'); args = @('sleep 1800')
            securityContext = @{ allowPrivilegeEscalation = $false; capabilities = @{ drop = @('ALL') } }
            resources = @{ requests = @{ cpu = '50m'; memory = '64Mi' }; limits = @{ memory = '512Mi' } }
            volumeMounts = @(@{ name = 'work'; mountPath = '/work' }, @{ name = 'auth'; mountPath = '/auth'; readOnly = $true })
        })
        volumes = @(@{ name = 'work'; emptyDir = @{} }, @{ name = 'auth'; secret = @{ secretName = $name } })
    }
}
try {
    $secret | ConvertTo-Json -Depth 20 | & kubectl --context $context apply -f -
    if ($LASTEXITCODE -ne 0) { throw '일회성 Registry 인증 설정에 실패했습니다.' }
    $pod | ConvertTo-Json -Depth 20 | & kubectl --context $context apply -f -
    if ($LASTEXITCODE -ne 0) { throw '이미지 전송 Pod 생성에 실패했습니다.' }
    & kubectl --context $context -n $namespace wait --for=condition=Ready "pod/$name" --timeout=180s
    if ($LASTEXITCODE -ne 0) { throw '이미지 전송 Pod가 준비되지 않았습니다.' }
    # Windows 드라이브의 콜론을 kubectl이 원격 Pod 구분자로 해석하지 않도록 로컬 상대 경로를 사용한다.
    Push-Location $scratch
    try { & kubectl --context $context -n $namespace cp image.tar "${name}:/work/image.tar" }
    finally { Pop-Location }
    if ($LASTEXITCODE -ne 0) { throw '이미지 보관 파일 전송에 실패했습니다.' }
    & kubectl --context $context -n $namespace exec $name -- skopeo copy --authfile /auth/config.json --dest-cert-dir /auth "docker-archive:/work/image.tar" "docker://$Image"
    if ($LASTEXITCODE -ne 0) { throw 'TLS 검증을 적용한 Harbor 이미지 전송에 실패했습니다.' }
} finally {
    # 이 작업이 생성한 이름의 일회성 Pod와 인증 Secret만 제거한다. 앱·PVC에는 접근하지 않는다.
    & kubectl --context $context -n $namespace delete pod,secret $name --ignore-not-found | Out-Null
}
Write-Host "Harbor 이미지 업로드 완료: $Image"
