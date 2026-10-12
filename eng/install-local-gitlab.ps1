[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$state = Join-Path $repo 'artifacts/infrastructure/private'
$context = 'docker-desktop'
$namespace = 'mits3-ci'
$ns = & kubectl --context $context get namespace $namespace -o json
if ($LASTEXITCODE -ne 0 -or (($ns -join "`n" | ConvertFrom-Json).metadata.labels.'app.kubernetes.io/part-of' -ne 'signal-forge-ci-test')) {
    throw '먼저 소유권이 확인된 로컬 검증 네임스페이스와 인증서를 준비하세요.'
}
foreach ($name in @('gitlab-postgres', 'gitlab-redis', 'gitlab-minio')) {
    $path = Join-Path $state "$name.clixml"
    if (-not (Test-Path $path)) {
        $password = [Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(32))
        [pscredential]::new('gitlab', (ConvertTo-SecureString $password -AsPlainText -Force)) | Export-Clixml $path
    }
    $credential = Import-Clixml $path
    $existing = & kubectl --context $context -n $namespace get secret $name --ignore-not-found -o name
    if ($LASTEXITCODE -ne 0) { throw 'Secret 상태 확인에 실패했습니다.' }
    if (-not $existing) {
        & kubectl --context $context -n $namespace create secret generic $name "--from-literal=password=$($credential.GetNetworkCredential().Password)"
        if ($LASTEXITCODE -ne 0) { throw 'GitLab 전용 Secret 생성에 실패했습니다.' }
    }
}
$credential = Import-Clixml (Join-Path $state 'gitlab-minio.clixml')
$connection = @"
provider: AWS
region: us-east-1
aws_access_key_id: gitlab
aws_secret_access_key: '$($credential.GetNetworkCredential().Password)'
endpoint: http://gitlab-minio:9000
path_style: true
"@
$existing = & kubectl --context $context -n $namespace get secret gitlab-object-storage --ignore-not-found -o name
if ($LASTEXITCODE -ne 0) { throw '객체 저장소 Secret 상태 확인에 실패했습니다.' }
if (-not $existing) {
    & kubectl --context $context -n $namespace create secret generic gitlab-object-storage "--from-literal=connection=$connection"
    if ($LASTEXITCODE -ne 0) { throw '객체 저장소 설정에 실패했습니다.' }
}
& kubectl --context $context apply -f (Join-Path $repo 'k8s/infrastructure/gitlab-dependencies.yaml')
if ($LASTEXITCODE -ne 0) { throw 'GitLab 의존 서비스 생성에 실패했습니다.' }
# 설정 오류를 수정한 뒤 재실행할 때, 종료가 확인된 검증용 마이그레이션 Job만 다시 생성한다.
# 실행 중인 Job·DB·PVC는 삭제하지 않는다.
$jobsJson = & kubectl --context $context -n $namespace get jobs -o json
if ($LASTEXITCODE -ne 0) { throw '초기화 Job 상태 조회에 실패했습니다.' }
$jobs = ($jobsJson -join "`n" | ConvertFrom-Json).items
foreach ($job in $jobs) {
    if ($job.metadata.name -like 'gitlab-migrations-*' -and $job.metadata.labels.app -eq 'migrations' -and
        $job.metadata.labels.release -eq 'gitlab' -and $job.metadata.annotations.'meta.helm.sh/release-namespace' -eq $namespace -and
        @($job.status.conditions | Where-Object { $_.type -eq 'Failed' -and $_.status -eq 'True' }).Count) {
        & kubectl --context $context -n $namespace delete job $job.metadata.name
        if ($LASTEXITCODE -ne 0) { throw '실패가 확인된 초기화 Job 정리에 실패했습니다.' }
    }
}
& helm upgrade --install gitlab signal-forge-gitlab/gitlab --version 10.4.2 --kube-context $context --namespace $namespace -f (Join-Path $repo 'k8s/infrastructure/gitlab-values.yaml') --timeout 10m
if ($LASTEXITCODE -ne 0) { throw 'GitLab 설치에 실패했습니다.' }
& kubectl --context $context apply -f (Join-Path $repo 'k8s/infrastructure/gitlab-proxy.yaml')
if ($LASTEXITCODE -ne 0) { throw 'GitLab HTTPS 프록시 생성에 실패했습니다.' }
