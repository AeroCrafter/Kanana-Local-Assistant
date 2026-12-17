import Foundation

/// Convert general help questions to a fixed, non-secret query before the
/// conversation store, memory, classification or inference sees the input.
enum PrivateHelp {
    static func sanitized(_ question:String)->String? {
        guard question.utf8.count<=360 else{return nil}
        let compact=question.replacingOccurrences(of:#"[ .,?!]+"#,with:"",options:.regularExpression)
        let tail="(?:하는)?(?:방법|절차|어떻게|어떡해|어떻게해|어떻게하나요|어떻게해요|어디서해|어디서해요)(?:을|를)?(?:한문장으로|간단히|쉽게)?(?:알려줘|알려주세요|설명해줘|알려줄래|문의)?"
        let prefix="^(?:로그인|계정)?(?:비밀번호|비번|패스워드)(?:가|를|을)?"
        if compact.range(of:prefix+"(?:(?:잊었어|잊어버렸어|잊어버렸어요|까먹었어|분실했어)(?:공식)?|공식)?(?:재설정|변경|찾기|바꾸는|찾는)"+tail+"$",options:.regularExpression) != nil {
            return "로그인 암호를 잊었을 때 공식 앱에서 재설정하는 일반적인 절차를 한 문장으로 알려줘."
        }
        if compact.range(of:prefix+"(?:잊었어|잊어버렸어|잊어버렸어요|까먹었어|분실했어)(?:어떻게해|어떡해|어떡하지)?$",options:.regularExpression) != nil {
            return "로그인 암호를 잊었을 때 공식 앱에서 재설정하는 일반적인 절차를 한 문장으로 알려줘."
        }
        if compact.range(of:"^인증번호(?:가)?(?:안와|안와요|안올때|오지않아요|안오는데)(?:어떻게해|어떡해|어떡하지|어떻게해야해)?$",options:.regularExpression) != nil {
            return "로그인 확인 문자가 도착하지 않을 때 확인할 사항을 짧게 알려줘."
        }
        return nil
    }
}
