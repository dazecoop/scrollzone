#!/bin/zsh
# One-time: creates a self-signed code-signing identity in a private keychain (.signing/,
# not in git). Builds signed with it keep the same identity, so macOS remembers the
# Accessibility permission across rebuilds (ad-hoc signing changes identity every build).
set -euo pipefail
cd "${0:A:h}"
dir=.signing
kc=$PWD/$dir/signing.keychain-db
pw=scrollzone-local
[[ -f $kc ]] && { echo "Already exists: $kc"; exit 0; }
mkdir -p $dir
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -keyout $dir/key.pem -out $dir/cert.pem -subj "/CN=ScrollZone Local Signing" \
  -addext "keyUsage=critical,digitalSignature" \
  -addext "extendedKeyUsage=critical,codeSigning" \
  -addext "basicConstraints=critical,CA:false" 2>/dev/null
# Old-style PKCS#12 encryption: `security import` can't read the newer default.
openssl pkcs12 -export -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 \
  -inkey $dir/key.pem -in $dir/cert.pem -out $dir/id.p12 -passout pass:$pw
security create-keychain -p $pw $kc
security set-keychain-settings $kc   # never auto-lock
security unlock-keychain -p $pw $kc
security import $dir/id.p12 -k $kc -P $pw -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k $pw $kc >/dev/null
rm $dir/key.pem $dir/id.p12
echo "Created $kc"
