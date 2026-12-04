import Foundation
import Security

let query: [String:Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "Natasha Balon · Özel Tünel",
    kSecAttrAccount as String: "tunnel-runtime",
    kSecAttrSynchronizable as String: false
]
var status = errSecParam
switch CommandLine.arguments.dropFirst().first {
case "read":
    var read = query
    read[kSecReturnData as String] = true
    var item: CFTypeRef?
    status = SecItemCopyMatching(read as CFDictionary, &item)
    if status == errSecSuccess, let data = item as? Data {
        FileHandle.standardOutput.write(data)
    }
case "store":
    let data = FileHandle.standardInput.readDataToEndOfFile()
    guard data.count < 8192, let record = try? JSONDecoder().decode([String:String].self,from:data),
          record["id"]?.hasPrefix("tunnel_") == true, record["key"]?.isEmpty == false else { exit(2) }
    var acl: SecAccess?
    // Empty list of always-trusted applications: macOS mediates secret reads.
    status = SecAccessCreate("Natasha Balon tünel anahtarı" as CFString, [] as CFArray, &acl)
    if status == errSecSuccess, let acl = acl {
        var add = query
        add[kSecAttrAccess as String] = acl
        add[kSecValueData as String] = data
        status = SecItemAdd(add as CFDictionary,nil)
    }
default: exit(2)
}
if status == errSecItemNotFound { exit(44) }
if status != errSecSuccess { fputs("Keychain işlemi tamamlanamadı (OSStatus " + String(status) + ").\n",stderr); exit(1) }
