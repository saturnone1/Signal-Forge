$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'local-infrastructure-api.ps1')
$private = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../artifacts/infrastructure/private'))
$admin = Import-Clixml (Join-Path $private 'harbor-admin.clixml')
$client = New-Mits3LocalClient 18444
$client.DefaultRequestHeaders.Host = 'harbor.mits3.internal'
$basic = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("$($admin.UserName):$($admin.GetNetworkCredential().Password)"))
$client.DefaultRequestHeaders.Authorization = [Net.Http.Headers.AuthenticationHeaderValue]::new('Basic', $basic)
try {
    $projects = @(Invoke-Mits3LocalApi $client '/api/v2.0/projects?name=mits3')
    if (-not ($projects | Where-Object name -eq 'mits3')) {
        $null = Invoke-Mits3LocalApi $client '/api/v2.0/projects' POST @{ project_name = 'mits3'; metadata = @{ public = 'false' } }
    }
    # 각 Robot은 검증 프로젝트에만 접근한다. Push에 필요한 Pull 권한도 함께 부여한다.
    foreach ($purpose in @('push', 'pull')) {
        $saved = Join-Path $private "harbor-$purpose.clixml"
        if (Test-Path $saved) { continue }
        $access = @(@{ resource = 'repository'; action = 'pull' })
        if ($purpose -eq 'push') { $access += @{ resource = 'repository'; action = 'push' } }
        $robot = Invoke-Mits3LocalApi $client '/api/v2.0/robots' POST @{
            name = "signalforge-$purpose"; description = 'Signal Forge 로컬 CI 검증'; duration = 30; level = 'project';
            permissions = @(@{ kind = 'project'; namespace = 'mits3'; access = $access })
        }
        [pscredential]::new($robot.name, (ConvertTo-SecureString $robot.secret -AsPlainText -Force)) | Export-Clixml $saved
        Write-Host "검증 프로젝트의 $purpose 전용 Robot 생성 완료. 비밀값은 출력하지 않았습니다."
    }
    $projects = @(Invoke-Mits3LocalApi $client '/api/v2.0/projects?name=mits3')
    $projects | Where-Object name -eq 'mits3' | Select-Object name, project_id | ConvertTo-Json -Compress
} finally { $client.Dispose() }
