import Foundation

extension Session {
    func checkMarkets()async->[String:String]{
        let sample="제주 삼다수 500ml 20개"
        var fields=[String:String]()
        guard qaID != nil else{return fields}
        fields["relay"]=try? RelayFormat.settle.prepare("1.5만원 3명")
        fields["rejectPartial"]=String((try? RelayFormat.settle.prepare("1만5000원 3명"))==nil)
        fields["rejectSecret"]=String((try? RelayFormat.summary.prepare("인증번호 123456"))==nil)
        fields["term"]=MarketCatalog.term("네이버 쿠팡 지마켓에서 "+sample+" 가격 비교해줘")
        fields["shops"]=Mall.allCases.compactMap{$0.search(sample)?.host}.joined(separator:",")
        fields["workDesk"]=String((try? await validateWorkIndex())==true)
        do {
            let products=try await MarketCatalog.search(sample)
            fields["found"]=String(products.count)
            guard let product=products.first(where:{$0.title.contains("삼다수") && $0.title.contains("500ml") && $0.title.contains("20개")}) else{return fields}
            fields["product"]=product.title
            fields["productID"]=product.id
            let offers=try await MarketCatalog.load(product)
            fields["sellers"]=String(offers.count)
            for row in offers where Mall.allCases.map(\.rawValue).contains(row.shop){
                fields[row.shop]="\(row.price) + \(row.delivery) = \(row.total)"+(row.conditional ? " · 조건 확인":"")
            }
            fields["sorted"]=String(zip(offers,offers.dropFirst()).allSatisfy{a,b in a.conditional==b.conditional ? a.total<=b.total:!a.conditional})
        }catch{
            fields["priceError"]=String(describing:error).prefix(90).description
        }
        return fields
    }
    private func validateWorkIndex()async throws->Bool{
        let root=LocalHost.support.appendingPathComponent("AgentQA",isDirectory:true).appendingPathComponent(UUID().uuidString,isDirectory:true)
        let store=ConversationStore(root:root)
        try store.prepare()
        defer{try? FileManager.default.removeItem(at:root)}
        let sample="48,000원 3명이 나눠서 카톡으로 알려줘"
        guard var flow=AgentPlan.parse(sample) else{return false}
        flow.advanceLocally()
        let row=Line(text:"준비",pet:.dog,assignment:flow)
        try store.write(SavedConversation(id:UUID(),lines:[Line(text:sample),row],draft:""))
        let damaged=store.file(UUID())
        try Data("test".utf8).write(to:damaged,options:[.atomic,.completeFileProtection])
        let (all,skipped)=try store.workRows()
        return all.count==1 && skipped==1 && all.first?.matches("정산",filter:.active,today:true)==true
    }
}
