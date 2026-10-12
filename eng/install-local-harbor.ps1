[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$state = Join-Path $repo 'artifacts/infrastructure/private'
$context = 'docker-desktop'
$namespace = 'mits3-ci'
function Run-Kubectl([string[]]$Arguments) {
    & kubectl --context $context @Arguments
    if ($LASTEXITCODE -ne 0) { throw '로컬 검증 클러스터 명령에 실패했습니다.' }
}
Run-Kubectl @('get', 'nodes', '--request-timeout=10s', '-o', 'name')
$nsText = & kubectl --context $context get namespace $namespace --ignore-not-found -o json
if ($LASTEXITCODE -ne 0) { throw '네임스페이스 상태 확인에 실패했습니다.' }
if ($nsText) {
    $ns = ($nsText -join "`n") | ConvertFrom-Json
    if ($ns.metadata.labels.'app.kubernetes.io/part-of' -ne 'signal-forge-ci-test') {
        throw '기존 네임스페이스는 수정하지 않습니다. mits3-ci의 소유권을 확인하세요.'
    }
} else {
    Run-Kubectl @('create', 'namespace', $namespace)
    Run-Kubectl @('label', 'namespace', $namespace, 'app.kubernetes.io/part-of=signal-forge-ci-test')
}
New-Item -ItemType Directory -Path $state -Force | Out-Null
if (-not (Test-Path (Join-Path $state 'ca.crt'))) {
    # 테스트 CA를 시스템 신뢰 저장소에는 설치하지 않는다. 필요한 클라이언트에만 명시적으로 전달한다.
    $caKey = [Security.Cryptography.RSA]::Create(3072)
    $caRequest = [Security.Cryptography.X509Certificates.CertificateRequest]::new(
        'CN=Signal Forge local CI test CA', $caKey, [Security.Cryptography.HashAlgorithmName]::SHA256,
        [Security.Cryptography.RSASignaturePadding]::Pkcs1)
    $caRequest.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509BasicConstraintsExtension]::new($true, $false, 0, $true))
    $caRequest.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509KeyUsageExtension]::new(
        [Security.Cryptography.X509Certificates.X509KeyUsageFlags]::KeyCertSign -bor [Security.Cryptography.X509Certificates.X509KeyUsageFlags]::CrlSign, $true))
    $ca = $caRequest.CreateSelfSigned([DateTimeOffset]::UtcNow.AddMinutes(-5), [DateTimeOffset]::UtcNow.AddDays(90))
    $serverKey = [Security.Cryptography.RSA]::Create(3072)
    $request = [Security.Cryptography.X509Certificates.CertificateRequest]::new(
        'CN=harbor.mits3.internal', $serverKey, [Security.Cryptography.HashAlgorithmName]::SHA256,
        [Security.Cryptography.RSASignaturePadding]::Pkcs1)
    $san = [Security.Cryptography.X509Certificates.SubjectAlternativeNameBuilder]::new()
    foreach ($hostName in @('harbor.mits3.internal', 'gitlab.mits3.internal', 'localhost')) { $san.AddDnsName($hostName) }
    $san.AddIpAddress([Net.IPAddress]::Loopback)
    $request.CertificateExtensions.Add($san.Build())
    $request.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509BasicConstraintsExtension]::new($false, $false, 0, $true))
    $request.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509KeyUsageExtension]::new(
        [Security.Cryptography.X509Certificates.X509KeyUsageFlags]::DigitalSignature -bor [Security.Cryptography.X509Certificates.X509KeyUsageFlags]::KeyEncipherment, $true))
    $usages = [Security.Cryptography.OidCollection]::new()
    [void]$usages.Add([Security.Cryptography.Oid]::new('1.3.6.1.5.5.7.3.1'))
    $request.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension]::new($usages, $false))
    $certificate = $request.Create($ca, [DateTimeOffset]::UtcNow.AddMinutes(-5), [DateTimeOffset]::UtcNow.AddDays(30), [Security.Cryptography.RandomNumberGenerator]::GetBytes(16))
    $ca.ExportCertificatePem() | Set-Content (Join-Path $state 'ca.crt') -Encoding ascii
    $certificate.ExportCertificatePem() | Set-Content (Join-Path $state 'tls.crt') -Encoding ascii
    $serverKey.ExportPkcs8PrivateKeyPem() | Set-Content (Join-Path $state 'tls.key') -Encoding ascii
    $serverKey.Dispose(); $ca.Dispose(); $caKey.Dispose(); $certificate.Dispose()
}
$credentialPath = Join-Path $state 'harbor-admin.clixml'
if (-not (Test-Path $credentialPath)) {
    $password = [Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(32))
    [pscredential]::new('admin', (ConvertTo-SecureString $password -AsPlainText -Force)) | Export-Clixml $credentialPath
}
$credential = Import-Clixml $credentialPath
foreach ($secret in @('mits3-local-tls', 'harbor-admin')) {
    $existing = & kubectl --context $context -n $namespace get secret $secret --ignore-not-found -o name
    if ($LASTEXITCODE -ne 0) { throw '검증용 Secret 조회에 실패했습니다.' }
    if ($existing) { continue }
    if ($secret -eq 'mits3-local-tls') {
        Run-Kubectl @('-n', $namespace, 'create', 'secret', 'tls', $secret,
            "--cert=$(Join-Path $state 'tls.crt')", "--key=$(Join-Path $state 'tls.key')")
    } else {
        Run-Kubectl @('-n', $namespace, 'create', 'secret', 'generic', $secret,
            "--from-literal=password=$($credential.GetNetworkCredential().Password)")
    }
}
& helm upgrade --install harbor signal-forge-harbor/harbor --version 1.19.2 --kube-context $context --namespace $namespace -f (Join-Path $repo 'k8s/infrastructure/harbor-values.yaml')
if ($LASTEXITCODE -ne 0) { throw 'Harbor 설치에 실패했습니다.' }
$serviceIp = (& kubectl --context $context -n $namespace get service harbor -o 'jsonpath={.spec.clusterIP}') -join ''
if ($LASTEXITCODE -ne 0 -or $serviceIp -notmatch '^\d+\.\d+\.\d+\.\d+$') { throw 'Harbor 서비스 주소를 확인하지 못했습니다.' }
& kubectl --context $context -n $namespace create configmap harbor-service-address "--from-literal=ip=$serviceIp" --dry-run=client -o json | & kubectl --context $context apply -f -
if ($LASTEXITCODE -ne 0) { throw 'Harbor 서비스 주소 기록에 실패했습니다.' }
Write-Host '검증용 Harbor 설치를 요청했습니다. 비밀번호는 출력하지 않았으며 시스템 인증서 신뢰 설정도 변경하지 않았습니다.'
