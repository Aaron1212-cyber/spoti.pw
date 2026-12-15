import Foundation
import CryptoKit
import CommonCrypto
import Security

@objcMembers public final class SGCLFilenItem: SGCLDriveItem {
    public var parentUUID: String = ""
    public var chunks: Int = 0
    public var bucket: String = ""
    public var region: String = ""
    public var encryptionVersion: Int = 2
    public var encryptedMetadata: String = ""
    public var fileKey: String = ""
    public var filenFolder: Bool = false
    public override var isFolder: Bool { filenFolder }
    public override var isAudio: Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return ["mp3","m4a","m4p","m4r","m4v","mp4","3gp","3g2","mov","aac","wav","aiff","flac","ogg","opus"].contains(ext) || (mimeType ?? "").lowercased().hasPrefix("audio/")
    }
}

@objcMembers public final class SGCLFilenClient: NSObject {
    public static let shared = SGCLFilenClient()
    private let base = URL(string: "https://gateway.filen.io")!
    private let service = "com.cloudlocal.filen"
    private var apiKey: String?
    private var masterKeys: [String] = []
    private var rootUUID: String?
    private var email: String?

    public var signedIn: Bool { apiKey?.isEmpty == false }

    private func keychain(_ account: String) -> String? {
        let q: [String: Any] = [kSecClass as String:kSecClassGenericPassword,
                                kSecAttrService as String:service,
                                kSecAttrAccount as String:account,
                                kSecReturnData as String:true,
                                kSecMatchLimit as String:kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data:data, encoding:.utf8)
    }

    private func setKeychain(_ value: String?, account: String) {
        let q: [String: Any] = [kSecClass as String:kSecClassGenericPassword,
                                kSecAttrService as String:service,
                                kSecAttrAccount as String:account]
        SecItemDelete(q as CFDictionary)
        guard let value, let data = value.data(using:.utf8) else { return }
        var add = q
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    private func request(_ path: String, body: [String: Any]? = nil, authenticated: Bool = true,
                         completion: @escaping (Result<[String: Any], Error>) -> Void) {
        var req = URLRequest(url: URL(string:"https://gateway.filen.io/v3/\(path)")!)
        req.httpMethod = body == nil ? "GET" : "POST"
        req.setValue("application/json", forHTTPHeaderField:"Content-Type")
        if authenticated, let apiKey { req.setValue("Bearer " + apiKey, forHTTPHeaderField:"Authorization") }
        if let body, let data = try? JSONSerialization.data(withJSONObject:body) { req.httpBody = data }
        URLSession.shared.dataTask(with:req) { data, response, error in
            if let error { completion(.failure(error)); return }
            guard let http = response as? HTTPURLResponse, let data,
                  (200..<300).contains(http.statusCode) else {
                let status = (response as? HTTPURLResponse)?.statusCode ?? -1
                let message = data.flatMap { String(data:$0, encoding:.utf8) } ?? "Filen request failed"
                completion(.failure(NSError(domain:"SGCLFilen", code:status,
                    userInfo:[NSLocalizedDescriptionKey:"Filen HTTP \(status): \(message)"])))
                return
            }
            do {
                let json = try JSONSerialization.jsonObject(with:data) as? [String:Any] ?? [:]
                guard (json["status"] as? Bool) != false else {
                    throw NSError(domain:"SGCLFilen", code:2,
                        userInfo:[NSLocalizedDescriptionKey:(json["message"] as? String) ?? "Filen rejected the request"])
                }
                completion(.success(json["data"] as? [String:Any] ?? json))
            } catch { completion(.failure(error)) }
        }.resume()
    }

    private func hex(_ data: Data) -> String { data.map { String(format:"%02x",$0) }.joined() }

    private func pbkdf2(_ password: String, salt: String, iterations: UInt32, length: Int) throws -> Data {
        let p = Array(password.utf8), s = Array(salt.utf8)
        var out = [UInt8](repeating:0, count:length)
        let status = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), p, p.count,
            s, s.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA512), iterations, &out, length)
        guard status == kCCSuccess else {
            throw NSError(domain:"SGCLFilen", code:Int(status), userInfo:[NSLocalizedDescriptionKey:"Filen key derivation failed"])
        }
        return Data(out)
    }

    private func deriveLogin(_ password: String, salt: String) throws -> (String,String) {
        let derived = try pbkdf2(password, salt:salt, iterations:200_000, length:64)
        let master = hex(derived.prefix(32))
        let loginHalf = hex(derived.suffix(32))
        let loginData = Data(loginHalf.utf8)
        let digest = SHA512.hash(data:loginData)
        return (hex(Data(digest)), master)
    }

    private func transformedKey(_ key: String) throws -> SymmetricKey {
        let d = try pbkdf2(key, salt:key, iterations:1, length:32)
        return SymmetricKey(data:d)
    }

    private func decryptMetadata(_ value: String, keys: [String]? = nil) throws -> String {
        guard value.count > 15 else {
            throw NSError(domain:"SGCLFilen", code:3, userInfo:[NSLocalizedDescriptionKey:"Invalid Filen metadata"])
        }
        let version = String(value.prefix(3))
        let candidates = keys ?? masterKeys
        let ivText = String(value.dropFirst(3).prefix(version == "003" ? 24 : 12))
        let payloadText = String(value.dropFirst(version == "003" ? 27 : 15))
        guard let payload = Data(base64Encoded:payloadText), payload.count >= 16 else {
            throw NSError(domain:"SGCLFilen", code:4, userInfo:[NSLocalizedDescriptionKey:"Invalid encrypted Filen metadata"])
        }
        let iv: Data
        if version == "003" {
            var bytes:[UInt8] = []
            var index = ivText.startIndex
            while index < ivText.endIndex {
                let next = ivText.index(index, offsetBy:2)
                guard let byte = UInt8(ivText[index..<next], radix:16) else { throw NSError(domain:"SGCLFilen", code:4, userInfo:[NSLocalizedDescriptionKey:"Invalid Filen metadata nonce"]) }
                bytes.append(byte); index = next
            }
            iv = Data(bytes)
        } else if version == "002" {
            iv = Data(ivText.utf8)
        } else {
            throw NSError(domain:"SGCLFilen", code:3, userInfo:[NSLocalizedDescriptionKey:"Unsupported Filen metadata encryption version \(version)"])
        }
        let ciphertext = payload.dropLast(16), tag = payload.suffix(16)
        for key in candidates.reversed() {
            do {
                let keyData = version == "003" ? Data(stride(from:0, to:key.count, by:2).compactMap { i in
                    let a = key.index(key.startIndex, offsetBy:i)
                    let b = key.index(a, offsetBy:2)
                    return UInt8(key[a..<b], radix:16)
                }) : try pbkdf2(key, salt:key, iterations:1, length:32)
                let box = try AES.GCM.SealedBox(nonce:AES.GCM.Nonce(data:iv),
                    ciphertext:Data(ciphertext), tag:Data(tag))
                let clear = try AES.GCM.open(box, using:SymmetricKey(data:keyData))
                if let text = String(data:clear, encoding:.utf8) { return text }
            } catch { continue }
        }
        throw NSError(domain:"SGCLFilen", code:5, userInfo:[NSLocalizedDescriptionKey:"Could not decrypt Filen metadata with any account master key"])
    }

    private func encryptMetadata(_ value: String, key: String) throws -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        let nonceString = String((0..<12).map { _ in alphabet[Int.random(in:0..<alphabet.count)] })
        let nonceBytes = Data(nonceString.utf8)
        let nonce = try AES.GCM.Nonce(data:nonceBytes)
        let box = try AES.GCM.seal(Data(value.utf8), using:transformedKey(key), nonce:nonce)
        let combined = box.ciphertext + box.tag
        return "002" + nonceString + combined.base64EncodedString()
    }

    public func signIn(_ address: String, password: String, twoFactorCode: String,
                       completion: @escaping (NSError?) -> Void) {
        request("auth/info", body:["email":address], authenticated:false) { result in
            switch result {
            case .failure(let error): DispatchQueue.main.async { completion(error as NSError) }
            case .success(let info):
                guard (info["authVersion"] as? NSNumber)?.intValue == 2, let salt = info["salt"] as? String else {
                    DispatchQueue.main.async { completion(NSError(domain:"SGCLFilen", code:6, userInfo:[NSLocalizedDescriptionKey:"Filen did not return the account salt"])) }; return
                }
                do {
                    let (loginPassword, masterKey) = try self.deriveLogin(password, salt:salt)
                    self.request("login", body:["email":address, "password":loginPassword,
                        "twoFactorCode":twoFactorCode.isEmpty ? "XXXXXX" : twoFactorCode,
                        "authVersion":2], authenticated:false) { login in
                        switch login {
                        case .failure(let error): DispatchQueue.main.async { completion(error as NSError) }
                        case .success(let data):
                            guard let token = data["apiKey"] as? String else {
                                DispatchQueue.main.async { completion(NSError(domain:"SGCLFilen", code:7, userInfo:[NSLocalizedDescriptionKey:"Filen login response was incomplete"])) }; return
                            }
                            do {
                                let encryptedMaster = try self.encryptMetadata(masterKey, key:masterKey)
                                self.apiKey = token
                                self.masterKeys = [masterKey]
                                self.request("user/masterKeys", body:["masterKeys":encryptedMaster]) { keysResult in
                                    switch keysResult {
                                    case .failure(let error): DispatchQueue.main.async { completion(error as NSError) }
                                    case .success(let keysData):
                                        do {
                                            if let encoded = (keysData["keys"] as? String) ?? (data["masterKeys"] as? String) {
                                                let plain = try self.decryptMetadata(encoded, keys:[masterKey])
                                                let all = plain.components(separatedBy:"|").filter { !$0.isEmpty }
                                                self.masterKeys = all.isEmpty ? [masterKey] : all
                                            } else {
                                                self.masterKeys = [masterKey]
                                            }
                                            self.email = address
                                            self.setKeychain(token, account:"api_key")
                                            self.setKeychain(self.masterKeys.joined(separator:"|"), account:"master_keys")
                                            self.setKeychain(address, account:"email")
                                            DispatchQueue.main.async { completion(nil) }
                                        } catch { DispatchQueue.main.async { completion(error as NSError) } }
                                    }
                                }
                            } catch { DispatchQueue.main.async { completion(error as NSError) } }
                        }
                    }
                } catch { DispatchQueue.main.async { completion(error as NSError) } }
            }
        }
    }

    public func restoreSession() {
        apiKey = keychain("api_key")
        if let keys = keychain("master_keys") { masterKeys = keys.components(separatedBy:"|").filter { !$0.isEmpty } }
        email = keychain("email")
    }

    public func signOut() {
        apiKey = nil; masterKeys = []; rootUUID = nil; email = nil
        setKeychain(nil, account:"api_key"); setKeychain(nil, account:"master_keys"); setKeychain(nil, account:"email")
    }

    private func decryptedJSON(_ value: String) throws -> [String:Any] {
        let text = try decryptMetadata(value)
        guard let data = text.data(using:.utf8),
              let object = try JSONSerialization.jsonObject(with:data) as? [String:Any] else {
            throw NSError(domain:"SGCLFilen", code:8, userInfo:[NSLocalizedDescriptionKey:"Invalid decrypted Filen item metadata"])
        }
        return object
    }

    public func listRoot(_ completion: @escaping ([SGCLDriveItem]?, NSError?) -> Void) {
        restoreSession()
        guard signedIn else {
            completion(nil, NSError(domain:"SGCLFilen", code:1, userInfo:[NSLocalizedDescriptionKey:"Sign in to Filen first"]))
            return
        }
        request("user/baseFolder") { result in
            switch result {
            case .failure(let error): DispatchQueue.main.async { completion(nil,error as NSError) }
            case .success(let data):
                guard let uuid = data["uuid"] as? String else {
                    DispatchQueue.main.async { completion(nil,NSError(domain:"SGCLFilen", code:9, userInfo:[NSLocalizedDescriptionKey:"Filen root folder was not returned"])) }; return
                }
                self.rootUUID = uuid
                self.listFolder(uuid, completion:completion)
            }
        }
    }

    public func listFolder(_ uuid: String, completion: @escaping ([SGCLDriveItem]?, NSError?) -> Void) {
        request("dir/content", body:["uuid":uuid]) { result in
            switch result {
            case .failure(let error): DispatchQueue.main.async { completion(nil,error as NSError) }
            case .success(let data):
                do {
                    var items:[SGCLDriveItem] = []
                    for raw in (data["folders"] as? [[String:Any]] ?? []) {
                        guard let folderID = raw["uuid"] as? String,
                              let encryptedName = raw["name"] as? String else { continue }
                        let folderText = (try? self.decryptMetadata(encryptedName)) ?? encryptedName
                        let folderObject = (folderText.data(using:.utf8).flatMap { try? JSONSerialization.jsonObject(with:$0) }) as? [String:Any]
                        let folderName = (folderObject?["name"] as? String) ?? folderText
                        let item = SGCLFilenItem()
                        item.identifier = folderID; item.name = folderName
                        item.mimeType = "application/vnd.filen.folder"; item.filenFolder = true
                        item.parentUUID = uuid
                        items.append(item)
                    }
                    for raw in (data["uploads"] as? [[String:Any]] ?? []) {
                        guard let fileID = raw["uuid"] as? String,
                              let encrypted = raw["metadata"] as? String else { continue }
                        let metadata = try self.decryptedJSON(encrypted)
                        let name = metadata["name"] as? String ?? "Untitled"
                        let item = SGCLFilenItem()
                        item.identifier = fileID; item.name = name
                        item.mimeType = metadata["mime"] as? String ?? "application/octet-stream"
                        item.size = (metadata["size"] as? NSNumber)?.int64Value ?? -1
                        item.modified = Date(timeIntervalSince1970:((metadata["lastModified"] as? NSNumber)?.doubleValue ?? 0)/1000)
                        item.parentUUID = uuid
                        item.chunks = (raw["chunks"] as? NSNumber)?.intValue ?? 0
                        item.bucket = raw["bucket"] as? String ?? ""
                        item.region = raw["region"] as? String ?? ""
                        item.encryptionVersion = (raw["version"] as? NSNumber)?.intValue ?? 2
                        item.encryptedMetadata = encrypted
                        item.fileKey = metadata["key"] as? String ?? ""
                        items.append(item)
                    }
                    DispatchQueue.main.async { completion(items,nil) }
                } catch { DispatchQueue.main.async { completion(nil,error as NSError) } }
            }
        }
    }

    public func download(_ item: SGCLFilenItem, completion: @escaping (URL?, NSError?) -> Void) {
        guard signedIn, (item.encryptionVersion == 2 || item.encryptionVersion == 3), !item.isFolder, item.chunks > 0, !item.bucket.isEmpty,
              !item.region.isEmpty, !item.fileKey.isEmpty else {
            completion(nil,NSError(domain:"SGCLFilen", code:10, userInfo:[NSLocalizedDescriptionKey:"Filen file metadata is incomplete"]))
            return
        }
        let finish: (URL?, NSError?) -> Void = { url, error in DispatchQueue.main.async { completion(url,error) } }
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        FileManager.default.createFile(atPath:destination.path, contents:nil)
        guard let handle = try? FileHandle(forWritingTo:destination) else {
            completion(nil,NSError(domain:"SGCLFilen", code:11, userInfo:[NSLocalizedDescriptionKey:"Could not create temporary download file"]))
            return
        }
        let hosts = ["egest.filen.io","egest.filen.net","egest.filen-1.net","egest.filen-2.net","egest.filen-3.net","egest.filen-4.net","egest.filen-5.net","egest.filen-6.net"]
        func fetch(_ index: Int) {
            if index >= item.chunks {
                try? handle.close()
                finish(destination,nil); return
            }
            let host = hosts[index % hosts.count]
            let url = URL(string:"https://\(host)/\(item.region)/\(item.bucket)/\(item.identifier)/\(index)")!
            var req = URLRequest(url:url)
            req.setValue("Bearer " + (self.apiKey ?? ""), forHTTPHeaderField:"Authorization")
            URLSession.shared.dataTask(with:req) { data, response, error in
                if let error { try? handle.close(); try? FileManager.default.removeItem(at:destination); finish(nil,error as NSError); return }
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                      let data, data.count >= 28 else {
                    try? handle.close(); try? FileManager.default.removeItem(at:destination)
                    finish(nil,NSError(domain:"SGCLFilen", code:(response as? HTTPURLResponse)?.statusCode ?? 12,
                        userInfo:[NSLocalizedDescriptionKey:"Filen chunk download failed"])); return
                }
                do {
                    let keyData: Data
                    let nonceData: Data
                    if item.encryptionVersion == 2 {
                        keyData = Data(item.fileKey.utf8)
                        nonceData = Data(data.prefix(12))
                    } else if item.encryptionVersion == 3, item.fileKey.count == 64 {
                        var bytes:[UInt8] = []
                        var index = item.fileKey.startIndex
                        while index < item.fileKey.endIndex {
                            let next = item.fileKey.index(index, offsetBy:2)
                            guard let byte = UInt8(item.fileKey[index..<next], radix:16) else { throw NSError(domain:"SGCLFilen", code:14, userInfo:[NSLocalizedDescriptionKey:"Invalid file key"]) }
                            bytes.append(byte); index = next
                        }
                        keyData = Data(bytes); nonceData = Data(data.prefix(12))
                    } else {
                        throw NSError(domain:"SGCLFilen", code:15, userInfo:[NSLocalizedDescriptionKey:"This Filen file uses an unsupported encryption version"])
                    }
                    let nonce = try AES.GCM.Nonce(data:nonceData)
                    let sealed = try AES.GCM.SealedBox(nonce:nonce, ciphertext:data.dropFirst(12).dropLast(16), tag:data.suffix(16))
                    let clear = try AES.GCM.open(sealed, using:SymmetricKey(data:keyData))
                    try handle.write(contentsOf:clear)
                    fetch(index+1)
                } catch {
                    try? handle.close(); try? FileManager.default.removeItem(at:destination)
                    finish(nil,NSError(domain:"SGCLFilen", code:13, userInfo:[NSLocalizedDescriptionKey:"Could not decrypt Filen audio chunk: \(error.localizedDescription)"]))
                }
            }.resume()
        }
        fetch(0)
    }
}
