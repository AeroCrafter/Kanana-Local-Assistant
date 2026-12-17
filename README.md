# 두부 AI · 한국어 아이폰 개인비서

**Powered by Kanana** · iOS 17+ · SwiftUI · 온디바이스 추론

아이폰 안에서 소풍 공지를 읽고, 배송비를 포함한 단가를 비교하고, 늦는다는 문자를 정중하게 다듬어 보세요.

[**30초 실기기 시연 보기**](media/DubuAI-30s.mp4)　·　[**Xcode로 실행하기**](iOS/README.md)　·　[**iOS 소스**](iOS/Sources)

[![두부 AI 세 가지 도구 시연](media/preview.jpg)](media/DubuAI-30s.mp4)

| 도구 | 이렇게 써 보세요 | 처리 방식 |
|---|---|---|
| 공지 세 줄 요약 | 파일 앱에서 공지 이미지를 선택하거나 본문을 붙여 넣으세요. | Apple Vision으로 글자를 읽고 원문에서 최대 세 문장을 추출합니다. |
| 묶음 가격 비교 | 묶음값과 수량, 배송비를 직접 입력하세요. | 같은 용량끼리 배송비를 더해 한 개당 가격을 계산합니다. 쇼핑몰 실시간 조회는 별도 메뉴입니다. |
| 답장 다듬기 | “오늘 회의에 10분 늦을 것 같아. 미안해.”를 정중하게 바꿔 보세요. | 카나나가 기기에서 문장을 직접 생성합니다. 열 보호 중에는 잠시 기다리거나 생성을 중단합니다. 내용 확인과 전송은 사용자가 합니다. |

공지와 단가 계산은 대화 모델을 받기 전에도 사용할 수 있습니다. 답장에는 아래 배포본의 chat-v1.kpack이 필요합니다. 영상은 iPhone 12 Pro에서 예시로 실행한 빌드 24의 화면 캡처를 편집한 30초 시연입니다. 예시 답장은 실제 24.5초 동안 13토큰을 생성했습니다. iOS 열 상태는 시작과 종료 모두 정상이었습니다. 한 번의 측정이며 대기 구간을 줄였습니다. 세 도구는 외부 AI 서버를 호출하지 않습니다. 날씨와 검색 등 다른 기능은 네트워크를 사용합니다.

[직접 작성한 앱 코드의 MIT 라이선스](iOS/LICENSE-MIT)와 [모델의 Kanana 라이선스](LICENSE)를 구분해 주세요. 이 저장소는 비공식 프로젝트입니다. 모델 다운로드 주소를 유지하기 위해 저장소 이름은 Kanana-Local-Assistant를 사용합니다.

## Kanana Local Assistant · 모델 배포본

한국어 개인비서용 [Kanana-2-o-1.3B](https://huggingface.co/kakaocorp/kanana-2-o-1.3b) 비공식 모델 배포본입니다. 앱 빌드 18에서 사용한 대화 v1 · 옴니 v1 · 도구 LoRA v1 · 요청 분류기 v2를 담았습니다. 기기별 사용 습관은 앱에 따로 저장되며 모델에 포함되지 않습니다.

## 업데이트한 가중치만 받기

[weights 폴더](weights)에 추가 학습한 비서 어댑터와 빠른 판단 모델을 담았습니다. 기존 대화·옴니 v1이 있으면 전체 패키지를 다시 받을 필요가 없습니다. 전용 앱용 파일은 [tools-v1.kpack](weights/tools-v1.kpack)과 [reflex-v2.kpack](weights/reflex-v2.kpack)입니다.

## 다운로드

- [추가 학습한 비서 LoRA만 받기 · 약 15 MB](https://raw.githubusercontent.com/dudqks0319-cpu/Kanana-Local-Assistant/main/weights/Kanana-Assistant-LoRA-v1.zip) — MLX 형식의 어댑터와 설정입니다. 별도 원본 모델이 필요합니다.
- [전체 기기용 가중치 · 약 3.08 GB](https://github.com/dudqks0319-cpu/Kanana-Local-Assistant/releases/tag/v1.0.0) — 전용 kpack 형식입니다. 앱과 실행 엔진은 포함하지 않습니다.

## 전체 패키지 복원

macOS 또는 Linux에서 GitHub CLI를 사용할 수 있다면 빈 폴더에서 다음 명령을 실행하세요.

```sh
gh release download v1.0.0 --repo dudqks0319-cpu/Kanana-Local-Assistant --pattern 'Kanana-BF16.tar.part*' --pattern SHA256SUMS
grep 'Kanana-BF16.tar.part' SHA256SUMS | shasum -a 256 -c - && cat Kanana-BF16.tar.part0[0-3] | tar -xf -
```

수동으로 받는 경우에도 네 조각과 SHA256SUMS를 한 폴더에 넣고 두 번째 줄을 실행하면 됩니다. 복원 후 Kanana-Local-Assistant 폴더의 models.json으로 각 파일 크기와 검증값을 확인할 수 있습니다.

## 평가와 사용 조건

프로젝트 내부 한국어 도구 요청 시험 259건에서 원본 114건, 채택한 V1은 231건을 통과했습니다. 평가 범위와 호환성은 [모델 카드](MODEL_CARD.md)를 참고하세요.

본 배포본과 파생물 사용자는 [Kanana Open License Agreement](LICENSE) 제2.2조의 금지된 사용에 관한 정책과 카카오의 책임 있는 AI 지침을 준수하고, 재배포 시 수령인에게도 해당 제한을 알리고 동일한 준수 의무를 적용해야 합니다. [Notice](Notice)와 제3조·제4조의 배포 및 상업적 이용 조건을 확인하세요.
