# DeskSticker 테스트하기

코드를 수정한 뒤 스티커가 잘 작동하는지 확인할 때 사용하세요. 테스트는 임시 폴더에서 실행하므로 지금 쓰는 스티커와 설정은 그대로 유지돼요.

## 전체 테스트 실행하기

Swift 6가 설치된 맥에서 터미널을 열고 `Package.swift`가 있는 폴더로 이동하세요. 그다음 아래 명령어를 입력하세요.

```sh
swift test
```

기존처럼 `sh test.sh`를 입력해도 돼요. 테스트 중에는 스티커와 작은 창이 잠깐 나타났다 사라져요. 끝날 때까지 화면 잠금을 풀어 두세요.

## 결과 확인하기

터미널 **맨 마지막 줄**을 확인하세요. 아래는 테스트 29개가 모두 통과한 예시예요.

```text
✔ Test run with 29 tests in 10 suites passed after 7.080 seconds.
```

- `passed`가 나오면 통과한 거예요.
- `failed`가 나오면 위로 스크롤해서 ✘ 표시를 찾으세요. 실패한 테스트 이름과 코드 위치를 볼 수 있어요.
- 중간에 `Executed 0 tests`가 보여도 마지막에 나오는 `Test run` 결과를 확인하세요.

## 원하는 기능만 확인하기

| 확인할 기능 | 터미널에 입력할 명령어 |
|---|---|
| 설정 복구 | `swift test --filter RecoveryTests` |
| 스티커와 오버레이 동시 사용, 편집과 입력 통과 | `swift test --filter 'Overlay(Window)?Tests'` |
| 스티커 고정과 우클릭 | `swift test --filter StickerLockTests` |
| 애니메이션 일시 정지와 재생 | `swift test --filter PlaybackTests` |
| CPU, RAM, FPS 계산과 하드웨어 표시 문구 (화면 없이 실행) | `swift test --filter 'DebugMetricsTests|DebugHardwareTests'` |
| 설정 창과 보관 용량 조회 | `swift test --filter 'SettingsWindowTests|archiveSummary'` |
| 디버그 오버레이와 재생 상태 (화면 필요) | `swift test --filter DebugModeTests` |
| 이미 저장한 WebP 프레임 재사용 | `swift test --filter WebPCacheTests/cacheHit` |

다른 테스트 이름은 `swift test list`로 확인할 수 있어요.

## 설정 창 실기 확인

`swift test --filter SettingsWindowTests`는 임시 창에서 로그인 등록 성공, 실패, 승인 대기와 권한 허용, 철회를 모의 상태로 검사합니다. 실제 로그인 항목과 손쉬운 사용 권한은 변경하지 않습니다.

Xcode에서는 `DeskStickerUI` 스킴과 **My Mac**을 선택하고 `Sources/SettingsLayout.swift`의 Canvas에서 전체 설정과 개별 페이지 4개가 표시되는지 확인합니다

아래 항목은 설정을 변경해도 되는 별도 테스트 계정에서 앱으로 확인하세요.

- **설정 → 일반**에서 로그인 시 자동 실행을 켜고, 승인이 필요하면 시스템 설정에서 승인한 뒤 앱으로 돌아와 표시 상태를 확인합니다
- 손쉬운 사용 권한을 허용하지 않은 상태에서 **항목 관리**의 자물쇠로 고정을 해제할 수 있는지 확인합니다
- 권한 변경 후 일반 화면으로 돌아와 상태가 갱신되는지 확인하고 고정한 항목의 우클릭 메뉴가 한 번만 열리는지 확인합니다
- 확인을 마치면 변경한 시스템 설정을 원래 상태로 돌립니다

## 새 테스트를 만들 때

### 테스트 파일은 어디에 저장하나요?

폴더를 직접 만들 필요는 없어요. [TestEnvironment](Helpers/TestEnvironment.swift)가 맥의 임시 폴더(`$TMPDIR`) 아래에 테스트마다 새 폴더를 만들고, 테스트가 끝나면 정리해요.

[StorageTests.swift](StorageTests.swift)에서는 이미 `env`를 준비해 뒀어요. 새 테스트 함수 안에서 `env.root`를 사용하면 돼요.

```swift
let file = env.root.appendingPathComponent("sample.txt")
try Data("테스트".utf8).write(to: file)
print(file.path)  // 터미널에서 실제 저장 위치 확인
```

### 창과 이미지 테스트

- **창을 띄우는 테스트**는 `WindowTests`에 추가하세요. 창이 서로 가리지 않도록 하나씩 실행돼요. `StickerSession`을 만든 뒤 `defer { session.close() }`를 넣으면 테스트가 끝날 때 창과 메뉴가 정리돼요.
- **테스트용 이미지**는 `StickerFactory`에서 가져오세요. WebP는 준비된 파일을 쓰고 PNG와 GIF는 임시 폴더에 만들어요.
- **재생 중인 창이 필요할 때**는 `try session.add(file, displayType: .overlay)`로 일반 앱 창 위에 띄우세요. 기본값인 스티커는 다른 창에 가려지면 재생이 멈춰요.
- **결과를 기다려야 할 때**는 `waitFor`를 쓰세요. 예를 들어 GIF 재생이 시작될 때까지 기다리려면 아래처럼 작성해요.

```swift
try await waitFor("GIF 재생 시작") { gif.animates }
```

결과를 확인한 뒤 다음 검사도 계속하려면 `#expect`를 쓰세요. 창이 없어서 크기를 잴 수 없는 경우처럼, 다음 검사를 진행할 수 없다면 `#require`로 해당 테스트를 멈추세요.
