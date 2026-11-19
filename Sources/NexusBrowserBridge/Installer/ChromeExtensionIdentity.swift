import CryptoKit
import Foundation

/// Identity of the Nexus Chromium extension.
///
/// The extension manifest (`BrowserExtensions/chrome/manifest.json`) carries a fixed
/// public key in `"key"`, which makes the extension ID stable for unpacked installs and
/// lets the native messaging manifest list it in `allowed_origins`. The matching private
/// key was discarded after generation; it is not needed for unpacked/enterprise installs.
public enum ChromeExtensionIdentity {
    /// Base64 DER SubjectPublicKeyInfo (RSA-2048) — identical to the manifest `"key"`.
    public static let publicKeyBase64 =
        "MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEApmrcUiFYbGy22XvZV0Zcb2Bh2d3bOurtzoYN2R3Hw2Fiubh5Ox1607S/" +
        "1Jnzs5pbOS9RQKubUIXhEuoRwhX6jnJgJGP+YeOFie2yXE7ROd3mdMC/sLDMJlO+xXsiqUKlNNdSScyR0GcjVJqsgzgv+1LlTtfG" +
        "SxvdRW0SkzTgx1VH4J6iXUZ2dqP0RG38nO1YJWmPYQxwHsJqhPcCb4mAQLNeyICDPPH0cg6N866M4XVCAEsvL0pyazYj2gklJwPW" +
        "Ee9OLrRXsoC/qZ5sjNDeEueyhPmx9o5VhrCTrkVl3AfQbrvmhqYXcdA618CBKy1odl1vB2GkOC2eC3o638MQXwIDAQAB"

    /// Extension ID derived from ``publicKeyBase64``.
    public static let extensionID = "nmnhkajmgppenbhgoeaggdecmedfajkg"

    /// `chrome-extension://<id>/` origin allowed to talk to the native host.
    public static var origin: String { "chrome-extension://\(extensionID)/" }

    /// Computes a Chromium extension ID: the first 128 bits of SHA-256 over the DER public
    /// key, written as 32 hex digits with 0-9a-f mapped to a-p.
    public static func extensionID(publicKeyBase64: String) -> String? {
        let compact = publicKeyBase64.filter { !$0.isWhitespace }
        guard let der = Data(base64Encoded: compact), !der.isEmpty else { return nil }
        let digest = SHA256.hash(data: der)
        let alphabet = Array("abcdefghijklmnop")
        var id = ""
        for byte in digest.prefix(16) {
            id.append(alphabet[Int(byte >> 4)])
            id.append(alphabet[Int(byte & 0x0f)])
        }
        return id
    }
}
