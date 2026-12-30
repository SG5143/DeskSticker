#!/bin/sh
# 오류나 누락된 변수는 무시하지 않고 즉시 중단
set -eu

# 저장소 루트를 기준으로 소스와 테스트 이미지를 찾음
cd "$(dirname "$0")/../.."

# 첫 번째 인자는 측정 종류, 두 번째 인자는 새 프로세스에서 반복할 횟수
if [ "$#" -gt 2 ]; then
    echo "Usage: sh docs/performance/measure.sh [displays|cycles|resume|quality|stability|headless|empty|still|one|four] [repeats]" >&2
    exit 2
fi
mode="${1:-headless}"
case "$mode" in
    displays|cycles|resume|quality|stability|headless|empty|still|one|four) ;;
    *) echo "Usage: sh docs/performance/measure.sh [displays|cycles|resume|quality|stability|headless|empty|still|one|four] [repeats]" >&2; exit 2 ;;
esac
repeats="${2:-1}"
case "$repeats" in
    ''|*[!0-9]*) echo "Repeat count must be a positive integer" >&2; exit 2 ;;
esac
if ! [ "$repeats" -ge 1 ]; then
    echo "Repeat count must be a positive integer" >&2
    exit 2
fi

# 컴파일 결과와 모듈 캐시를 이 실행 전용 임시 폴더에 생성
# 기존 제품 빌드 결과, 실행 중인 앱, 사용자 설정은 변경하지 않음
fixture="$PWD/Tests/Fixtures/moving-oval.webp"
if [ ! -r "$fixture" ]; then
    echo "Test image is unavailable" >&2
    exit 2
fi
work=$(mktemp -d)

# 성공, 실패 모두 이 스크립트가 새로 만든 빌드 폴더만 정리
trap 'rm -rf "$work"' EXIT

# Swift 6과 macOS 13 대상을 유지하며 제품의 main.swift 대신 측정용 진입점을 사용
# 최적화 빌드로 측정하되 앱 설치, 서명, 재실행은 하지 않음
swiftc -swift-version 6 -package-name DeskSticker \
    -target "$(uname -m)-apple-macosx13.0" -O -parse-as-library \
    -module-cache-path "$work/cache" Sources/*.swift StickerStore.swift docs/performance/Baseline.swift docs/performance/Stability.swift \
    -o "$work/baseline"
    
# 한 번 빌드하고 매 반복마다 새 프로세스에서 측정해 앱 내부 캐시를 공유하지 않음
# 시스템 파일 캐시는 비우지 않으며 실패한 반복 이후에는 실행을 중단
i=1
while [ "$i" -le "$repeats" ]; do
    echo "Run $i/$repeats"
    "$work/baseline" "$mode" "$fixture"
    i=$((i + 1))
done
