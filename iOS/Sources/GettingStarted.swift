import SwiftUI

struct GettingStarted:View {
    @ObservedObject var s:Session
    @Environment(\.dismiss) var dismiss
    let examples=[
        ("쇼핑 비교","cart","제주 삼다수 500ml 20개 가격 비교해줘"),
        ("기차와 일정","tram.fill","내일 오후 3시 서울에서 부산 KTX 2명 예매하고 일정에 넣고 가족에게 카톡으로 알려줘"),
        ("모임 정산","wonsign.circle","48,000원 3명이 나눠서 카톡으로 알려줘"),
        ("내일 준비","cloud.sun","내일 서울 날씨랑 일정 확인하고 카톡으로 알려줘"),
        ("알림 있는 일정","calendar","내일 오후 3시 회의 30분 동안 등록 10분 전 알림"),
        ("바로 쓰는 단축어","square.stack.3d.up","배터리 잔량 확인하고 밝기 35%로 맞추는 단축어 만들어줘"),
        ("번역","character.bubble","영어로 번역해줘: 내일 3시에 만나요")
    ]
    var body:some View{
        NavigationStack {
            List{
                Section{
                    HStack{
                        Portrait(pet:s.pet,width:52)
                        Text("예시를 고른 뒤 원하는 부분만 바꿔 보내세요.").font(.headline)
                    }
                    if !s.draft.clean.isEmpty {Text("작성 중인 글을 보존하려면 메뉴에서 새 대화를 먼저 열어 주세요.").font(.footnote)}
                    ForEach(examples.indices,id:\.self){i in
                        let example=examples[i]
                        Button{
                            s.suggestText(example.2)
                            dismiss()
                        }label:{
                            VStack(alignment:.leading,spacing:5){
                                Label(example.0,systemImage:example.1).font(.subheadline.bold())
                                Text(example.2).font(.callout).foregroundStyle(Color.ink)
                            }.padding(.vertical,5)
                        }.disabled(!s.draft.clean.isEmpty).accessibilityIdentifier("guide-\(i)")
                    }
                }
                Section("여러 앱을 이어서 쓰기"){
                    Text("① 다른 앱에서 글·사진·파일 한 건을 선택해 공유 → 두부 AI로 담으세요.")
                    Text("② 카나나의 공유함에서 원문 또는 정리한 내용을 확인하고 ‘다른 앱으로 전달하기’를 누르세요.")
                    Text("③ 카카오톡·문자·이메일·공유창이나 Apple 단축어를 선택하세요. 받는 사람과 전송은 직접 확인하세요.")
                }
                Section("내 방식으로 가르치기"){
                    Text("‘앞으로 아침 브리핑은 오늘 날짜와 배터리 잔량으로 바꿔줘’라고 보내세요. 화면을 확인하고 ‘기억하기’를 누르세요.")
                    Text("다음부터 ‘아침 브리핑’이라고만 해도 돼요. ‘배운 일’에서 동작을 바꾸거나 잊게 할 수 있어요.")
                    Text("Apple 단축어에서 ‘두부에게 한마디로 조회’에 ‘평소대로’ 또는 브리핑 이름을 넘기면 조회 결과를 받을 수 있어요. 밝기와 타이머는 카나나 앱에서 확인하세요.")
                }
                Section("나만의 단축어"){
                    Text("Apple 단축어에서 ‘카나나로 전달문 만들기’를 찾으세요. 입력한 글을 핵심 문장·정산·일정 문구로 바꿔 다음 동작에 넘길 수 있어요.")
                    Text("예시  입력 요청 → 카나나로 전달문 만들기 → 결과 보기 → 공유")
                }
                Section("계속하기"){
                    Text("입력창 위 ‘일 맡기기’에서 전체 작업함을 열면 이전 대화에 있던 일도 이어갈 수 있어요. 시계 버튼을 누르면 대화와 작성 중인 글을 볼 수 있습니다.")
                }
            }.scrollContentBackground(.hidden).background(Color.paper)
             .navigationTitle("사용법과 예시").navigationBarTitleDisplayMode(.inline)
             .toolbar{Button("닫기"){dismiss()}}
        }.tint(Color.clay)
    }
}
