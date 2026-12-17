import SwiftUI
import UIKit

// UIKit owns the in-progress marked range. SwiftUI receives the text without
// rewriting it (or moving the insertion point) while the Korean IME is active.
struct SearchEntry:UIViewRepresentable {
    let placeholder:String
    @Binding var text:String
    let identifier:String
    var submit:(()->Void)?
    init(_ title:String,text:Binding<String>,id:String,submit:(()->Void)?=nil){
        placeholder=title;_text=text;identifier=id;self.submit=submit
    }
    final class Editor:NSObject,UITextFieldDelegate{
        var owner:SearchEntry
        init(_ owner:SearchEntry){self.owner=owner}
        @objc func changed(_ view:UITextField){
            let value=view.text ?? ""
            if owner.text != value{owner.text=value}
        }
        func textFieldDidEndEditing(_ textField:UITextField){changed(textField)}
        func textFieldShouldReturn(_ textField:UITextField)->Bool{
            textField.resignFirstResponder()
            changed(textField)
            owner.submit?()
            return true
        }
    }
    func makeCoordinator()->Editor{Editor(self)}
    func makeUIView(context:Context)->UITextField{
        let f=UITextField()
        f.delegate=context.coordinator
        f.addTarget(context.coordinator,action:#selector(Editor.changed(_:)),for:.editingChanged)
        f.text=text;f.placeholder=placeholder;f.clearButtonMode = .whileEditing
        f.accessibilityIdentifier=identifier
        f.accessibilityLabel=placeholder
        f.adjustsFontForContentSizeCategory=true;f.font = .preferredFont(forTextStyle:.body)
        f.autocorrectionType = .no;f.autocapitalizationType = .none
        f.returnKeyType=submit==nil ? .done:.search
        f.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        return f
    }
    func updateUIView(_ view:UITextField,context:Context){
        context.coordinator.owner=self
        if !view.isFirstResponder && view.markedTextRange==nil && view.text != text{view.text=text}
    }
    func sizeThatFits(_ proposal:ProposedViewSize,uiView:UITextField,context:Context)->CGSize?{
        CGSize(width:proposal.width ?? 220,height:max(44,(uiView.font?.lineHeight ?? 24)+12))
    }
}

