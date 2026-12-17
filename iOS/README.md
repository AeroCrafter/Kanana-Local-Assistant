# 두부 AI 빌드 30 설치하기

**Powered by Kanana** · iOS 17 이상 · iPhone · Mac과 Xcode 필요 · 시뮬레이터는 Apple Silicon에서 검증

[앱 소스 ZIP](https://github.com/dudqks0319-cpu/Kanana-Local-Assistant/archive/refs/tags/v1.0.30.zip) · [8비트 모델 ZIP](https://github.com/dudqks0319-cpu/Kanana-Local-Assistant/releases/download/v1.0.30/Kanana-DubuAI-Q8.zip) · [실제 12 Pro 영상](../media/DubuAI-30s.mp4)

이 배포본은 직접 서명하는 개발용 앱입니다. iPhone에서 GitHub ZIP만 탭해서 설치할 수는 없습니다. Mac과 Xcode, Apple 계정이 필요합니다. 모델을 설치한 뒤에는 대화와 답장에 Mac, AI 서버, API 키가 필요하지 않습니다.

## 무엇을 받으면 되나요?

| 필요한 기능 | 받을 파일 |
|---|---|
| 공지 요약과 묶음 가격 비교 | 앱 소스 ZIP |
| 대화와 답장 | 앱 소스 ZIP과 앱 안에서 받는 8비트 모델 |
| 옴니 이미지·음성 분석 | 앱 소스 ZIP과 별도의 BF16 대화·옴니 파일 |

## 1. Mac에서 열기

앱 소스 ZIP을 풀고 **iOS → KananaRelayT7.xcodeproj**를 더블클릭하세요. 프로젝트 파일이 들어 있어 XcodeGen이나 추가 패키지는 필요 없습니다. 기존 설치자는 아래의 ‘기존 앱 업데이트’부터 확인하세요.

## 2. 한 번만 서명 설정하기

1. Xcode → Settings → Accounts에서 Apple 계정으로 로그인합니다.
2. 왼쪽 탐색기에서 파란 프로젝트를 선택하고 **PROJECT → KananaRelayT7 → Build Settings → All**에서 `DUBU_APP_ID`를 검색합니다. **Debug와 Release 모두** 본인의 고유한 값으로 설정합니다. 예를 들어 `org.example.DubuAI`의 example을 자신만의 영문·숫자 조합으로 바꾸세요. 확장과 공유 키체인 그룹도 이 값을 따릅니다.
3. **TARGETS**에서 **KananaRelayT7**과 **KananaShare** 모두 **Signing & Capabilities → Automatically manage signing**을 켜고 같은 Team을 선택하세요. UI 시험을 실행할 때는 OmniUITests에도 같은 Team을 선택합니다.
4. iPhone을 USB로 연결하고 잠금을 풉니다. 신뢰 및 개발자 모드 요청이 나오면 기기에서 진행합니다. 상단 스킴 **KananaRelayT7**과 본인 iPhone을 선택해 ▶︎ Run을 누릅니다.

무료 Personal Team 서명은 Apple 정책상 7일 뒤 다시 빌드해야 할 수 있습니다. 기기·계정·권한에 따라 서명이 제한될 수 있습니다. [Apple 기기 실행 안내](https://developer.apple.com/documentation/xcode/running-your-app-in-simulator-or-on-a-device)와 [계정별 제한](https://developer.apple.com/support/compare-memberships/)을 확인하세요.

## 3. iPhone에서 모델 설치하기

1. 두부 AI 첫 화면의 **대화 모델 설치하기** 또는 오른쪽 위 **설정**을 엽니다.
2. [모델 약관](../weights/LICENSE)을 확인한 뒤 **8비트 모델 받기**를 누릅니다. GitHub에서 1.37GB를 받습니다. Wi-Fi와 3GB 이상의 여유 공간을 권장합니다. 화면을 켜고 앱을 열어 두세요.
3. **8비트 대화 모델 설치됨**을 확인합니다. 첫 사용 시 파일 검증에 시간이 걸릴 수 있습니다.
4. **답장 다듬기 → 예시 넣기 → 답장 만들기**를 누르세요. 답장 아래의 **직접 생성 · 8비트** 표시를 확인하세요. 내용을 검토한 뒤 길게 눌러 복사할 수 있습니다. 자동으로 전송하지 않습니다.

### 직접 받은 파일이 있다면

[Kanana-DubuAI-Q8.zip](https://github.com/dudqks0319-cpu/Kanana-Local-Assistant/releases/download/v1.0.30/Kanana-DubuAI-Q8.zip)을 iPhone 파일 앱에 저장합니다. 설정 → **ZIP 또는 가중치 파일 열기**에서 받은 ZIP 자체 또는 압축을 풀어 나온 **Kanana-DubuAI-Q8.q8**을 고르세요. 다시 압축한 ZIP은 인식되지 않습니다. `qnorm.bin`은 앱에 포함돼 있어 별도로 선택하지 않습니다. 앱 소스 ZIP은 모델 파일로 사용할 수 없습니다.

기존 BF16 원본을 새로 받지 않아도 일반 대화와 답장, 공지 요약, 묶음 가격 비교를 쓸 수 있습니다. **옴니와 정밀 도구 분석**은 [기존 패키지 복원 안내](../README.md#전체-패키지-복원)를 참고하세요. 별도로 chat-v1.kpack을 등록하고 옴니는 omni-v1.kpack도 등록해야 합니다.

## 기존 앱 업데이트

기존 앱을 삭제하지 마세요. 예전 Xcode 프로젝트의 Team, 본체·공유 확장 Bundle Identifier, Keychain Sharing 그룹을 먼저 기록합니다. 새 프로젝트에서 **같은 Team과 기존 본체 ID**를 `DUBU_APP_ID`에 반영합니다. 기본값은 빌드 24와 동일하게 `org.example.DubuAI`입니다. 이전에 직접 바꾼 값은 자동으로 이관되지 않습니다.

- 확장 ID는 기본적으로 본체 ID에 `.Share`를 붙입니다. 기존 값이 다르면 KananaShare의 PRODUCT_BUNDLE_IDENTIFIER를 기존 값으로 지정하세요.
- `DUBU_INBOX_ID`의 기본값은 `$(DUBU_APP_ID).inbox`입니다. 기존 키체인 그룹이 다르다면 예전 그룹에서 `$(AppIdentifierPrefix)`에 해당하는 팀 접두사를 제외한 부분만 설정하세요. 두 대상의 서명 설정이 동일한 그룹을 가리키는지 확인합니다.
- 다른 ID로 설치하면 새 앱으로 인식돼 기존 대화나 공유함을 읽을 수 없습니다. 설정을 바꾼 뒤 XcodeGen을 다시 실행할 계획이라면 project.yml에도 같은 변경을 기록해 두세요.

## 문제가 있을 때

| 증상 | 확인할 항목 |
|---|---|
| 서명이 실패함 | 본체와 확장의 Team, 고유한 ID, Keychain Sharing 권한을 확인하세요. |
| ZIP 검증 실패 | 새 ZIP을 받거나 그 안의 .q8 파일을 선택하세요. 기존 파일은 검증이 끝나기 전까지 교체되지 않습니다. |
| 모델을 받을 수 없음 | 연결과 저장 공간을 확인한 후 재시도하세요. 대용량 다운로드는 중단되면 처음부터 다시 시작됩니다. |
| 다른 모델 활성화 | 기존 사용자 지정 가중치를 유지합니다. 호환되는 원본으로 되돌린 뒤 다시 시도하세요. |
| 기기 열 보호 | 온도가 내려간 뒤 시도하세요. 최대 60초 기다리며, 생성 중 과열 시 중단합니다. |
| 숫자나 말투가 바뀜 | 검증이 모든 오류를 잡지는 못합니다. 날짜·금액·약속과 수신 대상을 직접 확인해 주세요. |

## 개발 및 검증

- 모델을 등록하고 Xcode Test Navigator에서 DubuUI/testThree를 실행합니다. 고정된 예시로 세 기능과 비우기를 검사합니다. testCancelAndRetry는 첫 토큰 뒤 중지·재시도를 검사합니다.
- 8비트 추론은 정규화 벡터의 BF16 값을 유지합니다. 답장은 최대 64토큰, 정상 종료 토큰은 128010입니다. 모델 출력의 숫자·말투를 검사하고 임의로 문장을 바꾸지 않습니다.
- 공개판은 개인 개발 서명, 타사 앱 아이콘, 서명된 단축어, 샘플 음성 및 사용자 기록을 제외합니다. 사진·음성 입력은 별도 가중치와 권한이 필요합니다. 날씨·검색 등 외부 서비스를 사용하면 해당 요청이 외부로 나갑니다.
- [앱 코드 MIT](../LICENSE) · [모델 라이선스](../weights/LICENSE) · [배포 고지](../Notice) · [벤치마크](../benchmarks/iphone12pro/)
