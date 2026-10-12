param([string]$RtiHome = $env:NDDSHOME)
$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$dds = Join-Path $repo 'dependencies/DDSClient'
if (-not $RtiHome) { $RtiHome = 'C:/Program Files/rti_connext_dds-7.3.1' }
if (-not (Test-Path (Join-Path $dds 'tools/codegen/schema_modules.py'))) {
    throw 'DDSClient 소스가 없습니다. git submodule update --init --recursive를 먼저 실행하세요.'
}
$env:PYTHONUTF8 = '1'
& python (Join-Path $dds 'tools/codegen/schema_modules.py') --language 'c#' --rti-home $RtiHome --output (Join-Path $dds 'DDS_Nuget/generated')
if ($LASTEXITCODE -ne 0) { throw 'DDSClient 메시지 코드 생성에 실패했습니다.' }
Write-Host 'DDSClient 메시지 프로젝트와 모듈 목록을 생성했습니다. 이제 Signal Forge를 빌드하세요.'
