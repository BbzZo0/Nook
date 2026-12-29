import Foundation
import CryptoKit

// Maintainer tool. The private key lives outside the checkout, the app and its data folder.
let fm = FileManager.default
let directory = fm.homeDirectoryForCurrentUser.appendingPathComponent(".config/nook-release", isDirectory: true)
let file = directory.appendingPathComponent("ed25519.key")
let args = CommandLine.arguments
func fail(_ reason: String) -> Never {
    FileHandle.standardError.write(Data((reason + "\n").utf8))
    exit(1)
}
guard args.count == 2 || args.count == 3 else { fail("Usage: swift Scripts/SignUpdate.swift --init | archive.zip expectedPublicKey") }
do {
    if args.count == 2 {
        guard args[1] == "--init" else { fail("Expected --init") }
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if !fm.fileExists(atPath: file.path) {
            umask(0o077)
            let newKey = Curve25519.Signing.PrivateKey()
            try newKey.rawRepresentation.write(to: file, options: .withoutOverwriting)
        }
    }
    let info = try fm.attributesOfItem(atPath: file.path)
    guard info[.type] as? FileAttributeType == .typeRegular,
          let mode = info[.posixPermissions] as? Int, mode & 0o077 == 0 else { fail("Restrict key access to the owner.") }
    let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(contentsOf: file))
    let encoded = key.publicKey.rawRepresentation.base64EncodedString()
    if args.count == 2 { print(encoded) }
    else {
        guard args[2] == encoded else { fail("Wrong signing key for this build.") }
        let bytes = try Data(contentsOf: URL(fileURLWithPath: args[1]), options: .mappedIfSafe)
        let signature = try key.signature(for: bytes)
        guard key.publicKey.isValidSignature(signature, for: bytes) else { fail("Signature verification failed.") }
        print(signature.base64EncodedString())
    }
} catch { fail("Cannot load release key or archive. Check private key path and permissions.") }
