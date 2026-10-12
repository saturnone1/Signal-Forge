# 로컬 검증 전용 HTTPS 클라이언트. 시스템 CA 설정과 전역 TLS 검증을 변경하지 않는다.
if (-not ('Mits3LocalHttps' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Net;
using System.Net.Http;
using System.Net.Security;
using System.Security.Cryptography.X509Certificates;
public static class Mits3LocalHttps {
    public static HttpClient Create(string rootPath, int port) {
        var root = X509Certificate2.CreateFromPem(System.IO.File.ReadAllText(rootPath));
        var handler = new HttpClientHandler { AllowAutoRedirect = false };
        handler.ServerCertificateCustomValidationCallback = (request, certificate, ignored, errors) => {
            if (certificate == null || (errors & SslPolicyErrors.RemoteCertificateNameMismatch) != 0) return false;
            using (var chain = new X509Chain()) {
                chain.ChainPolicy.TrustMode = X509ChainTrustMode.CustomRootTrust;
                chain.ChainPolicy.CustomTrustStore.Add(root);
                // 이 테스트 CA는 CRL을 발급하지 않는다. 인증서 서명·만료·이름은 모두 검증한다.
                chain.ChainPolicy.RevocationMode = X509RevocationMode.NoCheck;
                chain.ChainPolicy.ApplicationPolicy.Add(new System.Security.Cryptography.Oid("1.3.6.1.5.5.7.3.1"));
                return chain.Build(certificate);
            }
        };
        return new HttpClient(handler) { BaseAddress = new Uri("https://127.0.0.1:" + port + "/"), Timeout = TimeSpan.FromSeconds(30) };
    }
}
'@
}
function New-Mits3LocalClient([int]$Port) {
    if ($Port -notin @(18443, 18444)) { throw '검증용 로컬 포트만 허용합니다.' }
    $root = Join-Path $PSScriptRoot '../artifacts/infrastructure/private/ca.crt'
    return [Mits3LocalHttps]::Create([IO.Path]::GetFullPath($root), $Port)
}
function Invoke-Mits3LocalApi([Net.Http.HttpClient]$Client, [string]$Path, [string]$Method = 'GET', $Body = $null, [bool]$CsrfRetried = $false) {
    if (-not $Path.StartsWith('/') -or $Path.StartsWith('//') -or $Path.Contains('://')) { throw '로컬 API 상대 경로만 허용합니다.' }
    $request = [Net.Http.HttpRequestMessage]::new([Net.Http.HttpMethod]::new($Method), $Path)
    if ($null -ne $Body) {
        $request.Content = [Net.Http.StringContent]::new(($Body | ConvertTo-Json -Depth 20 -Compress), [Text.Encoding]::UTF8, 'application/json')
    }
    try {
        $response = $Client.SendAsync($request).GetAwaiter().GetResult()
        try {
            $content = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            # Harbor의 세션 기반 CSRF 방어를 정상 프로토콜로 따른다. 검증을 끄거나 우회하지 않는다.
            $csrf = $null
            foreach ($header in $response.Headers) {
                if ($header.Key -eq 'X-Harbor-CSRF-Token') { $csrf = $header; break }
            }
            if ($csrf) {
                [void]$Client.DefaultRequestHeaders.Remove('X-Harbor-CSRF-Token')
                [void]$Client.DefaultRequestHeaders.TryAddWithoutValidation('X-Harbor-CSRF-Token', @($csrf.Value)[0])
            }
            if (-not $response.IsSuccessStatusCode) {
                # CSRF 토큰이 없는 첫 요청은 서버에서 거부되어 변경되지 않는다. 발급된 토큰으로 한 번만 재시도한다.
                if ([int]$response.StatusCode -eq 403 -and $csrf -and -not $CsrfRetried -and $content.Contains('CSRF token')) {
                    return Invoke-Mits3LocalApi $Client $Path $Method $Body $true
                }
                throw "로컬 API 응답 실패: $([int]$response.StatusCode) $Path"
            }
            if ($content) { return $content | ConvertFrom-Json }
        } finally { $response.Dispose() }
    } finally { $request.Dispose() }
}
