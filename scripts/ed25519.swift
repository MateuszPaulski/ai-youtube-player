// Ed25519 helper for the release signing key. Run: xcrun swift scripts/ed25519.swift <public-key|verify>.
import CryptoKit
import Foundation

func fail(_ message: String, _ code: Int32) -> Never {
    FileHandle.standardError.write(Data("ed25519: \(message)\n".utf8))
    exit(code)
}

let arguments = Array(CommandLine.arguments.dropFirst())

switch arguments.first {
case "public-key" where arguments.count == 1:
    // Never put the input in a message: it is the private key.
    var input = FileHandle.standardInput.readDataToEndOfFile()
    if let newline = input.firstIndex(of: 0x0A) { input = input[..<newline] }
    if input.last == 0x0D { input = input.dropLast() }
    guard let seed = Data(base64Encoded: input), seed.count == 32,
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: seed) else {
        fail("the key is not base64 of 32 bytes", 1)
    }
    print(key.publicKey.rawRepresentation.base64EncodedString())
case "verify" where arguments.count == 4:
    guard let publicBytes = Data(base64Encoded: arguments[1]),
          let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicBytes),
          let signature = Data(base64Encoded: arguments[2]), signature.count == 64,
          let file = FileManager.default.contents(atPath: arguments[3]) else {
        fail("the signature does not verify", 1)
    }
    if !key.isValidSignature(signature, for: file) { fail("the signature does not verify", 1) }
default:
    fail("usage: ed25519.swift public-key (key on stdin) | verify <public key base64> <signature base64> <file>", 2)
}
