#!/usr/bin/env bash
set -euo pipefail
repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
dds="${repo}/dependencies/DDSClient"
: "${NDDSHOME:?RTI SDK 설치 경로를 NDDSHOME에 지정하세요}"
[[ -x "${NDDSHOME}/bin/rtiddsgen" ]] || { echo 'Linux Runner에는 실행 가능한 bin/rtiddsgen을 포함한 Linux용 RTI SDK가 필요합니다. Windows SDK의 .bat 파일은 사용할 수 없습니다.' >&2; exit 1; }
[[ -f "${dds}/tools/codegen/schema_modules.py" ]] || { echo 'git submodule update --init --recursive를 먼저 실행하세요.' >&2; exit 1; }
export PYTHONUTF8=1
python3 "${dds}/tools/codegen/schema_modules.py" --language 'c#' --rti-home "${NDDSHOME}" --output "${dds}/DDS_Nuget/generated"
