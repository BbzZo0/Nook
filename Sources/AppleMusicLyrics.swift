import AppKit

/// Ask only an already-running Music for its current track. No AppleScript
/// interpreter, background helper, polling or access to the rest of the library.
enum AppleMusicLyrics {
    private typealias Descriptor = NSAppleEventDescriptor

    static func fetch(_ song: LyricSong) -> LyricSourceResult {
        guard song.player == .apple,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").first,
              !app.isTerminated else { return .unavailable }
        let target = Descriptor(processIdentifier: app.processIdentifier)
        func get(_ code: OSType, of container: Descriptor = .null()) throws -> Descriptor {
            try Task.checkCancellation()
            let field = Descriptor.record()
            field.setDescriptor(Descriptor(typeCode: typeProperty), forKeyword: AEKeyword(keyAEDesiredClass))
            field.setDescriptor(Descriptor(enumCode: OSType(formPropertyID)), forKeyword: AEKeyword(keyAEKeyForm))
            field.setDescriptor(Descriptor(typeCode: code), forKeyword: AEKeyword(keyAEKeyData))
            field.setDescriptor(container, forKeyword: AEKeyword(keyAEContainer))
            let event = Descriptor(eventClass: kAECoreSuite, eventID: kAEGetData, targetDescriptor: target,
                                   returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
            guard let object = field.coerce(toDescriptorType: typeObjectSpecifier) else { throw CocoaError(.fileReadUnknown) }
            event.setParam(object, forKeyword: keyDirectObject)
            let reply = try event.sendEvent(options: [.waitForReply, .neverInteract], timeout: 2)
            if let error = reply.paramDescriptor(forKeyword: keyErrorNumber), error.int32Value != 0 {
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(error.int32Value))
            }
            guard let value = reply.paramDescriptor(forKeyword: keyDirectObject) else { throw CocoaError(.fileReadUnknown) }
            return value
        }
        do {
            let track = try get(0x7054726B) // Music.sdef pTrk
            guard track.descriptorType == typeObjectSpecifier,
                  let title = try get(0x706E616D, of: track).stringValue, // pnam
                  let artist = try get(0x70417274, of: track).stringValue, // pArt
                  song.matches(title: title, artist: artist, seconds: try get(0x70447572, of: track).doubleValue)
            else { return .unmatched }
            guard let text = try get(0x704C7972, of: track).stringValue, text.utf8.count <= LyricSheet.limit,
                  let sheet = LyricSheet(Data(text.utf8)) else { return .unavailable }
            return .ready(sheet)
        } catch {
            return (error as NSError).code == Int(errAEEventNotPermitted) ? .permissionDenied : .unavailable
        }
    }
}
