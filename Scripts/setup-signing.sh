#!/bin/bash
# One-time provisioning for local builds. Do not trust the certificate as a root.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
keychain="$HOME/Library/Keychains/login.keychain-db"
name="Nook Local Signing ($(Scripts/bundle-id.sh))"
[[ -f "$keychain" ]] || { echo "找不到登录钥匙串。"; exit 1; }
if /usr/bin/security find-certificate -c "$name" "$keychain" >/dev/null 2>&1; then
    echo "已有 Nook 签名证书，保留原身份。"
    exit 0
fi
work=$(mktemp -d "${TMPDIR:-/tmp}/nook-sign.XXXXXX")
trap 'rm -rf -- "$work"' EXIT
xcrun clang -fobjc-arc -Wno-deprecated-declarations -framework Security -framework Foundation \
    Scripts/ImportSigningKey.m -o "$work/import"
printf '[req]\ndistinguished_name=dn\n[dn]\n' > "$work/req.cnf"
# The unencrypted private key only travels through this anonymous pipe.
/usr/bin/openssl req -new -newkey rsa:3072 -batch -x509 -nodes -sha256 -days 3650 \
    -config "$work/req.cnf" -subj "/CN=$name/" -keyout /dev/stdout \
    -addext 'basicConstraints=critical,CA:FALSE' -addext 'keyUsage=critical,digitalSignature' \
    -addext 'extendedKeyUsage=critical,codeSigning' | "$work/import" "$keychain"
echo "已在登录钥匙串中创建 Nook 本机签名。"
