# Signal Forge DDS

DDSClient를 사용하는 웹 기반 DDS 작업 도구입니다. .NET 9, Blazor, MudBlazor와 RTI Connext DDS 7.3.1을 사용합니다.

## 실행 후 설정

- 메시지 모듈: 빌드된 모듈을 선택합니다. 임의 XML 업로드로 실행 중 메시지 타입을 만들지는 않습니다.
- 토픽: UI에서 이름, 메시지 타입, 발행/구독 방향, QoS 프로파일을 선택합니다. DDSClient에는 코드로 등록합니다.
- 연결 설정: `connection.json`으로 가져오기·내보내기합니다. Topics XML은 필요하지 않습니다.
- QoS: 외부 `qos_profiles.xml`을 UI 또는 원문으로 수정할 수 있습니다. 모듈이나 앱을 다시 빌드할 필요가 없습니다.
- 기존 DDS 세션은 생성 당시 설정을 유지합니다. 저장한 변경본은 새 세션에 적용됩니다.
- 사용 중인 프로필도 편집·저장할 수 있지만 삭제는 해당 세션 종료 후 가능합니다.

## 메시지 모듈 추가·교체

DDSClient에서 생성·빌드한 C# 메시지 모듈 DLL과 정확히 대응하는 계약 XML을 함께 배치한 뒤 앱을 재시작합니다. Signal Forge 재빌드는 필요하지 않습니다.

```text
modules/
  DdsAmbassador.Messages.Telemetry.dll
  Telemetry.xml
  DdsAmbassador.Messages.Telemetry2.dll
  Telemetry2.xml
```

- 기본 모듈 경로는 실행 파일 옆 `modules` 폴더입니다.
- `SIGNAL_FORGE_MODULE_DIRECTORY`로 추가/교체 모듈 경로를 지정할 수 있습니다. 같은 DLL 이름이면 외부 경로의 모듈이 우선합니다.
- Docker Compose는 영구 볼륨의 `/app/data/modules`를 추가/교체 경로로 사용합니다.
- DLL과 XML이 일치하지 않거나 모듈 이름이 중복되면 시작을 실패시킵니다.
- 모듈은 실행 코드를 포함합니다. 신뢰하는 빌드 산출물만 관리자가 배치해야 합니다.
- DDSClient Core와 RTI 런타임에 호환되는 모듈이어야 합니다. 서로 다른 운영체제의 네이티브 RTI 런타임은 대체할 수 없습니다.
- 실행 중 DLL 덮어쓰기·핫 리로드는 지원하지 않습니다. 앱을 정지한 상태에서 배치하고 다시 시작하세요.
- 메시지 구조가 바뀌면 기존 토픽 선택이나 저장 payload도 새 타입에 맞게 수정해야 합니다.

## 프로필 저장

`data/dds-profiles.json`은 프로필 목록과 저장 버전을, 하위 프로필 버전 폴더는 연결 JSON·QoS XML·메시지 계약 스냅샷을 보관합니다. 기존 Topics XML 프로필은 읽기 전용 호환 경로에서 JSON으로 변환하며, 새 저장·내보내기는 Topics XML을 생성하지 않습니다. 이전 파일과 백업은 복구용으로 보존합니다.

저장 위치는 `DdsProfiles__StoragePath`로 지정할 수 있습니다. 여러 브라우저의 동시 편집은 목록 리비전으로 충돌을 감지합니다. 하나의 프로필 볼륨에는 앱 한 개를 실행하세요.

## 빌드·배포

DDSClient는 `dependencies/DDSClient` 서브모듈의 고정 커밋을 참조합니다. 부모 폴더의 별도 저장소는 필요하지 않습니다.

```powershell
git submodule update --init --recursive
.\eng\prepare-ddsclient.ps1
dotnet build .\ASAP.csproj --configuration Release
dotnet run --project .\ASAP.csproj
docker build --target final -t signal-forge:ddsclient .
```

빌드 시 모듈 목록은 DDSClient의 `DDS_Nuget/generated/BuiltModules.props`에서 가져오며, 선택한 DLL·XML을 배포 폴더로 복사합니다. XML 변경 후에는 먼저 DDSClient의 메시지 생성·빌드를 실행해야 합니다. Signal Forge 빌드 자체가 RTI 타입을 생성하지는 않습니다.

별도 빌드 목록은 `DdsModuleSelectionFile`, DDSClient 위치는 `DDSClientRoot`로 지정할 수 있습니다. Linux에서는 `NDDSHOME`을 지정하고 `bash eng/prepare-ddsclient.sh`로 코드를 생성합니다. 배포 후에는 새 모듈을 추가·교체하기 위해 앱을 다시 빌드할 필요가 없습니다.

토픽 설정과 송신 단계는 `XML 모듈 → 하위 메시지/토픽` 순서로 선택합니다. 수신 선택은 XML 모듈별로 펼쳐서 개별 또는 해당 모듈 전체를 선택합니다. 라이브러리 모듈(DDSSim 등)과 XML 내부 구분(STRUCT·MSG 등)은 별개입니다. `topLevel=false` 보조 타입과 열거형은 계약에서 확인만 가능하며 송수신 선택에는 등록된 메시지만 표시합니다.

## GitLab → Harbor → Kubernetes

`.gitlab-ci.yml`은 코드 생성·검증 → 이미지 빌드·Harbor 업로드 → 수동 Kubernetes 배포 순서입니다. 로컬 검증 인프라는 `k8s/infrastructure`와 `eng/install-local-*.ps1`로 구성하며 운영 설치와 분리합니다.

- GitLab 그룹/프로젝트: `mits3/signal-forge`, `mits3/ddsclient`, `mits3/dds_cpp`, `mits3/dds_nuget`.
- Harbor 프로젝트 제안: `mits3`. 실제 프로젝트를 먼저 생성해야 합니다.
- 폐쇄망에서는 네 저장소를 같은 그룹의 위 이름으로 반입하세요. 상대 서브모듈 URL을 사용하므로 외부 GitHub에 접근하지 않고 내부 저장소에서 고정 커밋을 가져옵니다.
- `dds-windows` 태그의 이 프로젝트 전용 Windows Shell Runner에 PowerShell 7·.NET 9·Python 3·Windows RTI SDK·Docker Linux 엔진/CLI를 준비합니다. 보호 브랜치의 신뢰하는 코드만 실행하며 다른 프로젝트나 외부 MR의 실행 권한을 부여하지 않습니다.
- Linux 생성 스크립트도 유지하지만 현재 파이프라인은 Windows Runner를 사용합니다. Linux로 변경할 때는 Linux용 RTI SDK와 해당 실행 환경을 별도로 준비해야 합니다.
- Runner가 Harbor와 .NET 기반 이미지에 접근할 수 있어야 합니다. 폐쇄망은 기반 이미지를 사전 반입하거나 Dockerfile의 FROM을 내부 미러로 바꿉니다. 사설 CA는 Runner와 Docker에 신뢰 인증서로 설치하고 TLS 검증을 끄지 않습니다.
- 비공개 서브모듈 저장소에 CI 작업 토큰 접근을 허용합니다. 서브모듈 커밋을 갱신해 Signal Forge에 푸시해야 새 DDSClient 버전이 빌드됩니다.
- CI 변수: `NDDSHOME`(SDK 경로), `HARBOR_USER`, `HARBOR_PASSWORD`(마스킹·보호), `HARBOR_REGISTRY`, `HARBOR_PROJECT`. 배포에는 제한된 권한의 `KUBECONFIG` 파일 변수가 추가로 필요합니다.
- 로컬 검증에서 Docker 엔진의 전역 CA를 바꾸지 않으려면 `HARBOR_PUBLISH_BACKEND=Kubernetes`와 `HARBOR_CA_CERT` 파일 변수를 사용합니다. 일회성 비특권 이미지 전송 Pod가 CA를 검증해 Harbor에 업로드하며 해당 작업의 Pod·인증 Secret만 정리합니다.
- 이미지 태그는 Signal Forge 전체 커밋 SHA입니다. 이 커밋이 DDSClient 서브모듈 커밋도 고정하므로 빌드를 재현할 수 있습니다. 이미지 업로드·배포는 보호 브랜치에서만 수행하며 배포는 수동입니다.
- Kubernetes는 `k8s/signal-forge.yaml`의 실제 이미지 태그와 namespace/PVC/Secret을 먼저 준비해야 합니다. `rti-license` 파일 Secret과 `harbor-pull` 이미지 pull Secret은 소스에 넣지 않습니다.
- 추가/교체 모듈은 PVC의 `/app/data/modules`를 사용합니다. 모듈 변경은 Pod를 정지한 상태에서 반영하며 기존 Core와 호환되어야 합니다.

폐쇄망 주소는 `https://gitlab.mits3.internal`, `https://harbor.mits3.internal`입니다. 실제 서버·DNS·인증서를 준비한 뒤 내부 저장소 URL을 등록하세요.

배포 준비 상태는 PowerShell 7에서 `./eng/check-cicd-environment.ps1 -RequireServers`로 확인합니다. 클러스터·서버·TLS 상태만 읽으며 설치나 설정 변경은 수행하지 않습니다. GitLab·Harbor 프로젝트와 Runner 등록·권한은 별도로 준비해야 합니다.

RTI 라이선스는 `RTI_LICENSE_FILE`로 별도 제공하세요. Docker Compose는 `deploy/compose.yaml`, Kubernetes 자료는 `k8s/`에 있습니다. 라이선스·개인 키·실제 사용자 데이터는 소스 번들에 넣지 않습니다.

## 송수신·검증

일반 발행은 구독자 발견을 기다리지 않습니다. 과거 메시지 재생 여부는 QoS durability 정책에 따릅니다. UI 이력은 세션당 최근 50건으로 제한하지만 수신 이벤트와 누적 개수는 모두 처리합니다.

RTI가 제공한 원본 발행 시각이 있으면 수신 지연을 표시하고, 없으면 지연값을 만들지 않습니다. 서로 다른 PC의 시각 차이는 지연값에 영향을 줄 수 있습니다.

```powershell
./eng/test-dds-integration.ps1 -Docker -RuntimeStress
```

실제 DDS 부하 검사는 유효한 라이선스와 Docker가 필요합니다. 격리된 루프백 환경에서 실행하며 현재 앱 세션을 조작하지 않습니다. JSON 연결 설정·프로필 저장·모듈 로딩에 대한 검사 모드는 통합 검사 프로그램의 `--settings-regression`, `--module-catalog`입니다.
