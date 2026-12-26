import CryptoKit
import Foundation

/// A purchase as Xcode's test store would sign it. Only a dev server accepts
/// one, from anybody, so this key protects nothing.
enum TestPayment {
    private static let key = "MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgJegpAMCBGOKPxBI4EZ6gi9kHcSgpoeLpbzOiu2pHwAGhRANCAAQjazNXM/R/cBF/ySh69/PJnvf6dDHqsc7I4SosgnrTs6amEHSutDp7NM10TKqgzach1MS6EdS9OiQBMuYb9dW7"
    private static let certificate = "MIIBiTCCAS+gAwIBAgIUDWxZhOVUvBH4+zPinjHmCEAN/a8wCgYIKoZIzj0EAwIwGjEYMBYGA1UEAwwPbGVuc0RNIFVJIHRlc3RzMB4XDTI2MTIyNjAzMTgxM1oXDTQ2MTIyMTAzMTgxM1owGjEYMBYGA1UEAwwPbGVuc0RNIFVJIHRlc3RzMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEI2szVzP0f3ARf8koevfzyZ73+nQx6rHOyOEqLIJ607OmphB0rrQ6ezTNdEyqoM2nIdTEuhHUvTokATLmG/XVu6NTMFEwHQYDVR0OBBYEFC0jC8tbbuB0/3JmbOZrXGYsZGvSMB8GA1UdIwQYMBaAFC0jC8tbbuB0/3JmbOZrXGYsZGvSMA8GA1UdEwEB/wQFMAMBAf8wCgYIKoZIzj0EAwIDSAAwRQIhAKTwfv7ZlcVSehhnrruHkmB8R4/EtjVgZy6Uv8k2nqD8AiAKYQJjIjixWy0dd3/3T868O1jn2kiV+d8sZNhcxxn9Yw=="

    static func token(account: String, until: Date) throws -> String {
        func part(_ data: Data) -> String {
            data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }
        func millis(_ date: Date) -> Int { Int(date.timeIntervalSince1970 * 1000) }
        let head = try JSONSerialization.data(withJSONObject: ["alg": "ES256", "x5c": [certificate]] as [String: Any])
        let body = try JSONSerialization.data(withJSONObject: [
            "transactionId": "1", "originalTransactionId": "1", "appAccountToken": account, "bundleId": "com.lensdm.app.dev",
            "productId": "com.lensdm.app.dev.basic.monthly", "type": "Auto-Renewable Subscription", "inAppOwnershipType": "PURCHASED",
            "environment": "Xcode", "expiresDate": millis(until), "signedDate": millis(.now),
        ] as [String: Any])
        let text = part(head) + "." + part(body)
        let signer = try P256.Signing.PrivateKey(derRepresentation: Data(base64Encoded: key)!)
        return text + "." + part(try signer.signature(for: Data(text.utf8)).rawRepresentation)
    }
}
