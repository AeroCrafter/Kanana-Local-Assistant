# 두부 AI에 기여하기

버그는 [Issues](https://github.com/dudqks0319-cpu/Kanana-Local-Assistant/issues)에서 제보할 수 있습니다. 기기 모델, iOS 버전, 앱 빌드, 가중치 형식, 재현 단계와 기대한 결과를 함께 적어 주세요. 대화 기록이나 인증 정보, 원본 사진, 기기 일련번호, 서명 파일은 올리지 마세요.

1. [설치 가이드](iOS/README.md)로 프로젝트를 열고 합성 예시로 문제를 재현합니다.
2. 코드 변경은 원인별로 나눕니다. 프로젝트에 파일을 추가한다면 project.yml과 Xcode 프로젝트가 일치하는지 확인합니다. 개인 Team이나 Bundle Identifier를 커밋하지 마세요.
3. 시뮬레이터에서 Q8SetupUI/testSettingsEntry를 실행합니다. 모델 설치 후에는 DubuUI/testThree로 확인합니다. 추론 중지에 영향을 주는 변경이라면 testCancelAndRetry도 확인합니다.
4. PR에는 시험 환경과 실패·미실행 항목을 함께 적습니다. 정밀도나 속도를 비교할 때는 [측정 조건](benchmarks/iphone12pro/)을 참고해 시간과 답장 원문을 구분해 주세요.

직접 작성한 앱 기여 코드는 [MIT](LICENSE)를 따릅니다. 모델 파생물에는 [별도 라이선스](weights/LICENSE)가 적용됩니다.
