import AppKit

/// Ask only an already-running Music for its current track. No AppleScript
/// interpreter, background helper, polling or access to the rest of the library.
enum AppleMusicLyrics {
    private typealias Descriptor = NSAppleEventDescriptor

    static func fetch(_ song: LyricSong) -> LyricSourceResult {
        guard song.player == .apple,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").first,
              !app.isTerminated else { return .unavailable }
        let bridge = Bridge(target: Descriptor(processIdentifier: app.processIdentifier))
        func get(_ code: OSType, of container: Descriptor = .null()) throws -> Descriptor {
            try bridge.get(code, of: container)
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

    private struct Bridge {
        let target: Descriptor
        func fieldDescriptor(_ code: OSType, of container: Descriptor = .null()) throws -> Descriptor {
            try Task.checkCancellation()
            let field = Descriptor.record()
            field.setDescriptor(Descriptor(typeCode: typeProperty), forKeyword: AEKeyword(keyAEDesiredClass))
            field.setDescriptor(Descriptor(enumCode: OSType(formPropertyID)), forKeyword: AEKeyword(keyAEKeyForm))
            field.setDescriptor(Descriptor(typeCode: code), forKeyword: AEKeyword(keyAEKeyData))
            field.setDescriptor(container, forKeyword: AEKeyword(keyAEContainer))
            guard let object = field.coerce(toDescriptorType: typeObjectSpecifier) else { throw CocoaError(.fileReadUnknown) }
            return object
        }
        func event(_ id: AEEventID, property: Descriptor, value: Descriptor? = nil) throws -> Descriptor {
            let event = Descriptor(eventClass: kAECoreSuite, eventID: id, targetDescriptor: target,
                                   returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
            event.setParam(property, forKeyword: keyDirectObject)
            if let value { event.setParam(value, forKeyword: keyAEData) }
            let reply = try event.sendEvent(options: [.waitForReply, .neverInteract], timeout: 2)
            if let error = reply.paramDescriptor(forKeyword: keyErrorNumber), error.int32Value != 0 {
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(error.int32Value))
            }
            if id == kAESetData { return .null() }
            guard let value = reply.paramDescriptor(forKeyword: keyDirectObject) else { throw CocoaError(.fileReadUnknown) }
            return value
        }
        func get(_ code: OSType, of container: Descriptor = .null()) throws -> Descriptor {
            try event(kAEGetData, property: fieldDescriptor(code, of: container))
        }
    }

    static func favorite(_ song: LyricSong, pid: pid_t, desired: Bool, valid: () -> Bool) -> PlayerFavorite.Result {
        let bridge = Bridge(target: Descriptor(processIdentifier: pid))
        do {
            let track = try bridge.get(0x7054726B)
            guard track.descriptorType == typeObjectSpecifier,
                  let title = try bridge.get(0x706E616D, of: track).stringValue,
                  let artist = try bridge.get(0x70417274, of: track).stringValue,
                  song.matches(title: title, artist: artist, seconds: try bridge.get(0x70447572, of: track).doubleValue),
                  valid() else { return .changed }
            let loved: OSType = 0x704C6F76 // Music.sdef pLov
            let current = try bridge.get(loved, of: track)
            guard let flag = current.coerce(toDescriptorType: typeBoolean), valid() else { return .unavailable }
            if flag.booleanValue == desired { return .confirmed }
            _ = try bridge.event(kAESetData, property: bridge.fieldDescriptor(loved, of: track),
                                 value: Descriptor(boolean: desired))
            return try bridge.get(loved, of: track).coerce(toDescriptorType: typeBoolean)?.booleanValue == desired ? .confirmed : .uncertain
        } catch {
            return (error as NSError).code == Int(errAEEventNotPermitted) ? .denied : .unavailable
        }
    }
}
