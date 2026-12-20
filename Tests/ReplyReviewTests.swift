import Foundation

@main
enum ReplyReviewTests {
    static func main() {
        let original = "12.17. 오후 3시까지 1.5시간 남았어."
        let polite = "12.17. 오후 3시까지 1.5시간 남았습니다."
        let spans = ReplyReview.numbers(original)
        precondition(spans == ["12.17", "3", "1.5"])
        precondition(ReplyReview.numbers(polite) == spans)
        precondition(ReplyReview.numbers("3시와 1.5시간") != ReplyReview.numbers("1.5시와 3시간"))
        precondition(ReplyReview.isPolite(polite))
        for changed in ["12.18. 오후 3시까지 1.5시간 남았습니다.", "12.17. 오후 3시까지 15시간 남았습니다."] {
            precondition(ReplyReview.numbers(changed) != spans, changed)
        }
        precondition(!ReplyReview.isPolite("늦을 것 같아, 죄송합니다."))
        precondition(ReplyReview.isPolite("늦을 것 같습니다. 죄송합니다."))
        for minus in ["-", "−"] {
            let negative = ReplyReview.numbers("\(minus)20도입니다.")
            precondition(negative == ["-20"])
            precondition(negative != ReplyReview.numbers("20도입니다."), "Lost sign: \(minus)20")
        }
        print("ReplyReview synthetic tests passed")
    }
}
