#import <Foundation/Foundation.h>
#import <Security/Security.h>

// Import a signing-only, non-exportable private key directly from a pipe.
static void check(OSStatus status) {
    if (status != errSecSuccess) {
        fprintf(stderr, "Keychain error %d\n", (int) status);
        exit(1);
    }
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 2) return 1;
        SecKeychainRef keychain = NULL;
        SecTrustedApplicationRef codesign = NULL;
        SecAccessRef access = NULL;
        check(SecKeychainOpen(argv[1], &keychain));
        check(SecTrustedApplicationCreateFromPath("/usr/bin/codesign", &codesign));
        check(SecAccessCreate(CFSTR("Nook Local Signing"), (__bridge CFArrayRef)@[(__bridge id)codesign], &access));
        SecItemImportExportKeyParameters options = {
            .version = SEC_KEY_IMPORT_EXPORT_PARAMS_VERSION,
            .accessRef = access,
            .keyUsage = (__bridge CFArrayRef)@[(__bridge id)kSecAttrCanSign],
            .keyAttributes = (__bridge CFArrayRef)@[(__bridge id)kSecAttrIsPermanent, (__bridge id)kSecAttrIsSensitive]
        };
        NSData *data = NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile;
        SecExternalFormat format = kSecFormatPEMSequence;
        check(SecItemImport((__bridge CFDataRef)data, NULL, &format, NULL, 0, &options, keychain, NULL));
    }
    return 0;
}
