[CmdletBinding()]
param(
    [string]$Context = 'docker-desktop',
    [uri]$GitLabUrl = 'https://gitlab.mits3.internal',
    [uri]$HarborUrl = 'https://harbor.mits3.internal',
    [switch]$RequireServers
)
$ErrorActionPreference = 'Stop'
$results = [Collections.Generic.List[object]]::new()
function Record-Check([string]$Name, [bool]$Ready, [string]$Detail) {
    $results.Add([pscustomobject]@{ Item = $Name; Ready = $Ready; Detail = $Detail })
}
# 진단은 설정 변경·설치·클러스터 초기화·Secret 조회를 하지 않는다.
foreach ($command in @('docker', 'kubectl', 'helm')) {
    $found = Get-Command $command -ErrorAction SilentlyContinue
    Record-Check $command ([bool]$found) $(if ($found) { $found.Source } else { '실행 파일이 없습니다.' })
}
$clusterReady = $false
if (Get-Command kubectl -ErrorAction SilentlyContinue) {
    $nodesText = & kubectl --context $Context --request-timeout=5s get nodes -o json 2>$null
    if ($LASTEXITCODE -eq 0) {
        $nodes = ($nodesText -join "`n" | ConvertFrom-Json).items
        $clusterReady = @($nodes).Count -gt 0 -and @($nodes | Where-Object {
            -not @($_.status.conditions | Where-Object { $_.type -eq 'Ready' -and $_.status -eq 'True' }).Count
        }).Count -eq 0
    }
}
Record-Check 'Kubernetes' $clusterReady $(if ($clusterReady) { "$Context 노드 준비 완료" } else { "$Context API 연결 또는 노드 준비 상태를 확인하세요." })
foreach ($server in @(@{ Name = 'GitLab'; Url = $GitLabUrl; Path = '/-/health' },
                      @{ Name = 'Harbor'; Url = $HarborUrl; Path = '/api/v2.0/health' })) {
    if ($server.Url.Scheme -ne 'https' -or $server.Url.UserInfo -or $server.Url.Query) {
        throw '서버 주소는 계정·토큰·쿼리가 없는 HTTPS 주소여야 합니다.'
    }
    try {
        $response = Invoke-WebRequest ([uri]::new($server.Url, $server.Path)) -TimeoutSec 5
        $ready = $response.StatusCode -eq 200
        if ($ready -and $server.Name -eq 'Harbor') { $ready = ($response.Content | ConvertFrom-Json).status -eq 'healthy' }
        Record-Check $server.Name $ready $(if ($ready) { 'HTTPS 상태 검사 통과' } else { '서버가 정상 상태를 보고하지 않았습니다.' })
    } catch {
        # 인증서 검증을 우회하지 않고, 오류 본문에 포함될 수 있는 서버 정보·자격 증명을 출력하지 않는다.
        Record-Check $server.Name $false 'DNS·서버 실행·인증서 신뢰·상태 검사 접근을 확인하세요.'
    }
}
$results | Format-Table -AutoSize
$required = if ($RequireServers) { $results } else { $results | Where-Object Item -NotIn @('GitLab', 'Harbor') }
if (@($required | Where-Object { -not $_.Ready }).Count) { exit 1 }
