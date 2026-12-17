import Foundation
import Security

// Both signed targets use the same single keychain access group. Never sync to iCloud.
enum InboxVault {
    private static let service="lab.local.KananaRelayT7.inbox.v1"
    static var query:[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:service,
         kSecAttrSynchronizable as String:false,
         kSecUseDataProtectionKeychain as String:true]
    }
    static func load(now:Date=Date())throws->[SharedItem] {
        var request=query
        request[kSecReturnAttributes as String]=true
        request[kSecReturnData as String]=true
        request[kSecMatchLimit as String]=kSecMatchLimitAll
        var value:CFTypeRef?
        let code=SecItemCopyMatching(request as CFDictionary,&value)
        if code==errSecItemNotFound{return []}
        guard code==errSecSuccess,let rows=value as? [[String:Any]] else{throw ImportFailure.locked}
        var entries=[SharedItem]()
        for row in rows {
            guard let account=row[kSecAttrAccount as String] as? String,let uuid=UUID(uuidString:account),
                  let data=row[kSecValueData as String] as? Data,data.count<=4096,
                  let item=try? JSONDecoder().decode(SharedItem.self,from:data),item.id==uuid else{continue}
            if item.expired(now) {try remove(uuid);continue}
            guard (try? SharedItem.validate(item.text)) != nil else{continue}
            entries.append(item)
        }
        return entries.sorted{$0.created>$1.created}
    }
    static func add(_ item:SharedItem)throws {
        try SharedItem.validate(item.text)
        let data=try JSONEncoder().encode(item)
        guard data.count<=4096 else {throw ImportFailure.tooLong}
        guard try load().count<SharedItem.maxCount else{throw ImportFailure.full}
        var attrs=query
        attrs[kSecAttrAccount as String]=item.id.uuidString
        attrs[kSecAttrAccessible as String]=kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        attrs[kSecValueData as String]=data
        guard SecItemAdd(attrs as CFDictionary,nil)==errSecSuccess else {throw ImportFailure.locked}
    }
    static func remove(_ id:UUID)throws {
        var attrs=query
        attrs[kSecAttrAccount as String]=id.uuidString
        let code=SecItemDelete(attrs as CFDictionary)
        guard code==errSecSuccess || code==errSecItemNotFound else{throw ImportFailure.locked}
    }
}
