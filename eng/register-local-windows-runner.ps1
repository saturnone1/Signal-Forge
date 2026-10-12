$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$runnerRoot = 'F:/SignalForge-CI-20261012'
$binary = Join-Path $runnerRoot 'gitlab-runner.exe'
$config = Join-Path $runnerRoot 'config.toml'
if (-not (Test-Path $binary)) { throw '공식 GitLab Runner 실행 파일을 먼저 준비하세요.' }
if (Test-Path $config) { throw '기존 Runner 설정을 덮어쓰지 않습니다.' }
$acl = Get-Acl -LiteralPath $runnerRoot
$acl.SetAccessRuleProtection($true, $false)
$inherit = [Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit'
foreach ($sid in @([Security.Principal.WindowsIdentity]::GetCurrent().User,
                  [Security.Principal.SecurityIdentifier]::new('S-1-5-18'),
                  [Security.Principal.SecurityIdentifier]::new('S-1-5-32-544'))) {
    $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($sid, 'FullControl', $inherit, 'None', 'Allow'))
}
Set-Acl -LiteralPath $runnerRoot -AclObject $acl
$credential = Import-Clixml (Join-Path $repo 'artifacts/infrastructure/private/gitlab-runner.clixml')
$env:CI_SERVER_URL = 'https://127.0.0.1:18443'
$env:CI_SERVER_TOKEN = $credential.GetNetworkCredential().Password
try {
    & $binary register --non-interactive --config $config --executor shell --shell pwsh --name 'signal-forge-local-windows' `
        --clone-url 'https://127.0.0.1:18443' `
        --tls-ca-file (Join-Path $repo 'artifacts/infrastructure/private/ca.crt') `
        --builds-dir (Join-Path $runnerRoot 'builds') --cache-dir (Join-Path $runnerRoot 'cache')
    if ($LASTEXITCODE -ne 0) { throw 'Windows Runner 등록에 실패했습니다.' }
} finally {
    [Environment]::SetEnvironmentVariable('CI_SERVER_TOKEN', $null, 'Process')
    [Environment]::SetEnvironmentVariable('CI_SERVER_URL', $null, 'Process')
}
Write-Host '프로젝트 전용 Windows Runner 등록 완료. Windows 서비스는 설치하지 않았습니다.'
