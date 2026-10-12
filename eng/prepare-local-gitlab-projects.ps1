$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'local-infrastructure-api.ps1')
$private = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../artifacts/infrastructure/private'))
$savedToken = Join-Path $private 'gitlab-bootstrap.clixml'
if (-not (Test-Path $savedToken)) {
    # 우리가 설치한 검증용 인스턴스의 bootstrap API 토큰이다. 토큰 값을 표준 출력에 쓰지 않는다.
    $ruby = @'
path = '/tmp/signal-forge-bootstrap-token'
unless File.exist?(path)
  user = User.find_by!(username: 'root')
  token = user.personal_access_tokens.create!(name: 'signal-forge-local-bootstrap', scopes: ['api', 'write_repository'], expires_at: Date.today + 7)
  value = SecureRandom.hex(24)
  token.set_token(value)
  token.save!
  File.open(path, 'w', 0600) { |file| file.write(value) }
end
'@
    & kubectl --context docker-desktop -n mits3-ci exec deployment/gitlab-toolbox -- gitlab-rails runner $ruby | Out-Null
    if ($LASTEXITCODE -ne 0) { throw '검증용 API 토큰 준비에 실패했습니다.' }
    $tokenValue = (& kubectl --context docker-desktop -n mits3-ci exec deployment/gitlab-toolbox -- cat /tmp/signal-forge-bootstrap-token 2>$null) -join ''
    if ($LASTEXITCODE -ne 0 -or -not $tokenValue) { throw '검증용 API 토큰을 가져오지 못했습니다.' }
    [pscredential]::new('root', (ConvertTo-SecureString $tokenValue.Trim() -AsPlainText -Force)) | Export-Clixml $savedToken
}
$token = Import-Clixml $savedToken
$client = New-Mits3LocalClient 18443
$client.DefaultRequestHeaders.Host = 'gitlab.mits3.internal'
$client.DefaultRequestHeaders.Add('PRIVATE-TOKEN', $token.GetNetworkCredential().Password)
try {
    $groups = @(Invoke-Mits3LocalApi $client '/api/v4/groups?search=mits3')
    $group = $groups | Where-Object full_path -eq 'mits3' | Select-Object -First 1
    if (-not $group) {
        $group = Invoke-Mits3LocalApi $client '/api/v4/groups' POST @{ name = 'mits3'; path = 'mits3'; visibility = 'private' }
    }
    $projects = @()
    foreach ($definition in @(@{ Name='Signal Forge'; Path='signal-forge' }, @{ Name='DDSClient'; Path='ddsclient' },
                              @{ Name='DDS_CPP'; Path='dds_cpp' }, @{ Name='DDS_Nuget'; Path='dds_nuget' })) {
        $path = 'mits3/' + $definition.Path
        $found = @(Invoke-Mits3LocalApi $client "/api/v4/groups/$($group.id)/projects?per_page=100") | Where-Object path_with_namespace -eq $path
        if (-not $found) {
            $found = Invoke-Mits3LocalApi $client '/api/v4/projects' POST @{
                name = $definition.Name; path = $definition.Path; namespace_id = $group.id; visibility = 'private'; initialize_with_readme = $false
            }
        }
        $projects += $found
    }
    $project = $projects | Where-Object path -eq 'signal-forge'
    $runnerFile = Join-Path $private 'gitlab-runner.clixml'
    if (-not (Test-Path $runnerFile)) {
        $runner = Invoke-Mits3LocalApi $client '/api/v4/user/runners' POST @{
            runner_type = 'project_type'; project_id = $project.id; description = 'Signal Forge 전용 로컬 Windows Runner'
            tag_list = @('dds-windows'); run_untagged = $false; locked = $true; access_level = 'ref_protected'
        }
        [pscredential]::new([string]$runner.id, (ConvertTo-SecureString $runner.token -AsPlainText -Force)) | Export-Clixml $runnerFile
    }
    $projects | Select-Object id,path_with_namespace | ConvertTo-Json -Compress
} finally { $client.Dispose() }
