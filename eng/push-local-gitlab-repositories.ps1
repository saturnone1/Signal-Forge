$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$private = Join-Path $repo 'artifacts/infrastructure/private'
$token = Import-Clixml (Join-Path $private 'gitlab-bootstrap.clixml')
# 인증 정보는 URL이나 영구 Git 설정에 넣지 않고 이 프로세스의 환경에만 전달한다.
$auth = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("root:$($token.GetNetworkCredential().Password)"))
$env:GIT_CONFIG_COUNT = '3'
$env:GIT_CONFIG_KEY_0 = 'http.sslBackend'; $env:GIT_CONFIG_VALUE_0 = 'openssl'
$env:GIT_CONFIG_KEY_1 = 'http.sslCAInfo'; $env:GIT_CONFIG_VALUE_1 = Join-Path $private 'ca.crt'
$env:GIT_CONFIG_KEY_2 = 'http.extraHeader'; $env:GIT_CONFIG_VALUE_2 = "Authorization: Basic $auth"
$env:GIT_TERMINAL_PROMPT = '0'
try {
    foreach ($entry in @(@{ Directory='dependencies/DDSClient/DDSCPP'; Project='dds_cpp' },
                         @{ Directory='dependencies/DDSClient/DDS_Nuget'; Project='dds_nuget' },
                         @{ Directory='dependencies/DDSClient'; Project='ddsclient' },
                         @{ Directory='.'; Project='signal-forge' })) {
        $directory = Join-Path $repo $entry.Directory
        if (& git -C $directory status --porcelain) { throw "커밋되지 않은 변경이 있습니다: $($entry.Project)" }
        & git -C $directory push "https://127.0.0.1:18443/mits3/$($entry.Project).git" HEAD:refs/heads/main
        if ($LASTEXITCODE -ne 0) { throw "GitLab 소스 푸시에 실패했습니다: $($entry.Project)" }
    }
} finally {
    foreach ($name in @('GIT_CONFIG_COUNT', 'GIT_CONFIG_KEY_0', 'GIT_CONFIG_VALUE_0', 'GIT_CONFIG_KEY_1', 'GIT_CONFIG_VALUE_1', 'GIT_CONFIG_KEY_2', 'GIT_CONFIG_VALUE_2')) {
        [Environment]::SetEnvironmentVariable($name, $null, 'Process')
    }
}
