# ReplyReview 회귀 테스트

저장소 루트에서 Swift와 Foundation만으로 실행합니다. 모델이나 기기, 실제 대화는 필요 없습니다.

```sh
tmp=$(mktemp -d)
swiftc iOS/Sources/ReplyReview.swift Tests/ReplyReviewTests.swift -o "$tmp/review"
"$tmp/review"
```

수정 전에는 `ReplyReview.numbers("−20도")`와 `ReplyReview.numbers("20도")`가 모두 `["20"]`을 반환했습니다. 유니코드 마이너스(−)와 ASCII 마이너스(-)는 같은 음수 부호이므로 둘 다 `["-20"]`으로 읽어야 합니다. 부호가 사라지면 두 숫자 목록이 달라야 합니다.

합성 문장으로 날짜, 소수점, 숫자 순서, 반말과 존댓말이 섞인 문장도 확인합니다.
