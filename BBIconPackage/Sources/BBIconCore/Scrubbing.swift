import BBConnectKit
import Foundation

/// `text` with every occurrence of `secret` — a pairing's credential, the
/// local access token — replaced by `Pairing.redacted`, the marker every
/// rendering of a secret uses.
func scrubbing(_ secret: String, from text: String) -> String {
    guard !secret.isEmpty else { return text }
    return text.replacingOccurrences(of: secret, with: Pairing.redacted)
}
