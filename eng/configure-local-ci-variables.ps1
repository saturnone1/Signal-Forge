$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'local-infrastructure-api.ps1')
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$private = Join-Path $repo 'artifacts/infrastructure/private'
& kubectl --context docker-desktop apply -f (Join-Path $repo 'k8s/infrastructure/ci-rbac.yaml')
if ($LASTEXITCODE -ne 0) { throw 'CI 전용 권한 구성에 실패했습니다.' }
$server = (& kubectl --context docker-desktop config view --minify --raw -o 'jsonpath={.clusters[0].cluster.server}') -join ''
$caData = (& kubectl --context docker-desktop config view --minify --raw -o 'jsonpath={.clusters[0].cluster.certificate-authority-data}') -join ''
$saToken = (& kubectl --context docker-desktop -n signal-forge-build create token signal-forge-ci --duration=24h) -join ''
if ($LASTEXITCODE -ne 0 -or -not $saToken) { throw '제한된 CI 토큰 발급에 실패했습니다.' }
$kubeconfig = @{
    apiVersion='v1'; kind='Config'; 'current-context'='docker-desktop'
    clusters=@(@{name='docker-desktop';cluster=@{server=$server;'certificate-authority-data'=$caData}})
    users=@(@{name='signal-forge-ci';user=@{token=$saToken}})
    contexts=@(@{name='docker-desktop';context=@{cluster='docker-desktop';user='signal-forge-ci';namespace='signal-forge'}})
} | ConvertTo-Json -Depth 12
$push = Import-Clixml (Join-Path $private 'harbor-push.clixml')
$apiToken = Import-Clixml (Join-Path $private 'gitlab-bootstrap.clixml')
$client = New-Mits3LocalClient 18443
$client.DefaultRequestHeaders.Host='gitlab.mits3.internal'
$client.DefaultRequestHeaders.Add('PRIVATE-TOKEN', $apiToken.GetNetworkCredential().Password)
try {
    $variables = @(
        @{key='HARBOR_USER';value=$push.UserName},
        @{key='HARBOR_PASSWORD';value=$push.GetNetworkCredential().Password;masked=$true},
        @{key='HARBOR_PUBLISH_BACKEND';value='Kubernetes'},
        @{key='K8S_BUILD_NAMESPACE';value='signal-forge-build'},
        @{key='HARBOR_NAMESPACE';value='mits3-ci'},
        @{key='KUBE_CONTEXT';value='docker-desktop'},
        @{key='KUBECONFIG';value=$kubeconfig;variable_type='file'},
        @{key='HARBOR_CA_CERT';value=[IO.File]::ReadAllText((Join-Path $private 'ca.crt'));variable_type='file'},
        @{key='NDDSHOME';value='C:/Program Files/rti_connext_dds-7.3.1'},
        @{key='GIT_CONFIG_COUNT';value='1'},
        @{key='GIT_CONFIG_KEY_0';value='http.sslBackend'},
        @{key='GIT_CONFIG_VALUE_0';value='openssl'}
    )
    $existing = @(Invoke-Mits3LocalApi $client '/api/v4/projects/1/variables?per_page=100')
    foreach ($variable in $variables) {
        $variable.protected=$true; $variable.raw=$true
        if ($existing | Where-Object key -eq $variable.key) {
            $null=Invoke-Mits3LocalApi $client ("/api/v4/projects/1/variables/"+$variable.key) PUT $variable
        } else { $null=Invoke-Mits3LocalApi $client '/api/v4/projects/1/variables' POST $variable }
        Write-Host "CI 변수 구성 완료: $($variable.key) (값 비공개)"
    }
} finally { $client.Dispose() }
