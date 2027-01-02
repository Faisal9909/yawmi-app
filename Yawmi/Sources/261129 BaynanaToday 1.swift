import Foundation
import Security
import UIKit

extension BaynanaList {
    /// «بيننا» يكتب ملاحظاته المفتوحة في Keychain مشترك بين تطبيقات الحساب نفسه.
    /// البيانات تبقى هناك بعد حذف «بيننا»، فلا تُقرأ إلا وهو مثبت.
    @MainActor static func load() -> [BaynanaNote]? {
        guard let url = URL(string: "baynana://home"), UIApplication.shared.canOpenURL(url) else { return nil }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "baynana-open-notes",
            kSecAttrAccount as String: "v1",
            kSecAttrAccessGroup as String: "3YD9HVBSBL.com.alasbali.shared",
            kSecReturnData as String: true
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode([BaynanaNote].self, from: data)
    }
}

extension AppModel {
    func refreshBaynana() {
        guard let notes = BaynanaList.load(), let next = BaynanaList.apply(notes, to: state) else { return }
        update { $0 = next }
    }
}
