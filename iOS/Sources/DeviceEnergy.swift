import SwiftUI

@MainActor final class DeviceEnergy:ObservableObject {
    static let shared=DeviceEnergy()
    @Published private(set) var heat=ProcessInfo.processInfo.thermalState.rawValue
    @Published private(set) var saving=ProcessInfo.processInfo.isLowPowerModeEnabled
    @Published private(set) var battery:Int?
    var paused:Bool {heat>=2}
    var reduced:Bool {heat==1 || saving || (battery ?? 100)<=20}
    var label:String {
        if paused{return "열 보호 중 · 계산과 일정은 사용 가능"}
        if reduced {return "절전 처리 · 대화 가능"}
        return "일반 처리 · 대화 가능"
    }
    var detail:String {
        let state=["정상","다소 높음","높음","매우 높음"]
        return "기기 열 상태 "+(state.indices.contains(heat) ? state[heat]:"확인 중")+(battery.map{" · 배터리 \($0)%"} ?? "")+(saving ? " · 저전력 모드":"")
    }
    func refresh(){
        let device=UIDevice.current
        if !device.isBatteryMonitoringEnabled {device.isBatteryMonitoringEnabled=true}
        let remaining=device.batteryLevel
        battery=remaining<0 ? nil:Int((remaining*100).rounded())
        heat=ProcessInfo.processInfo.thermalState.rawValue
        saving=ProcessInfo.processInfo.isLowPowerModeEnabled
        InferenceControl.shared.updateBattery(battery)
    }
}
struct EnergyPanel:View {
    @ObservedObject var energy=DeviceEnergy.shared
    var body:some View {
        VStack(alignment:.leading,spacing:6){
            Label(energy.label,systemImage:energy.paused ? "thermometer.high":"iphone")
                .font(.subheadline.bold()).foregroundStyle(Color.clay)
            Text(energy.detail).font(.footnote).accessibilityIdentifier("energyStatus")
            Text("살짝 따뜻할 때나 저전력 모드, 배터리 20% 이하에서는 생성 연산을 줄여요. 열이 높아지면 생성은 쉬고 기본 도구는 유지해요.").font(.footnote).foregroundStyle(.secondary)
        }
    }
}
