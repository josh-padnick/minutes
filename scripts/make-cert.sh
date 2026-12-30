#!/bin/sh
# Makes a certificate for signing Minutes on this Mac, so macOS keeps its permissions between builds.
# It goes in your login keychain, only `codesign` may use it, and its private key cannot be exported. macOS does
# not trust it for anything else, and it means nothing on other Macs. Run once; build-app.sh finds it by name.
#
# To remove it: security delete-identity -c "Minutes Local Signing"
set -eu
name="Minutes Local Signing"
keychain=$(security login-keychain | sed 's/^ *"//; s/"$//')

if security find-certificate -c "$name" "$keychain" >/dev/null 2>&1; then
  echo "\"$name\" already exists."
  exit 0
fi

umask 077
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
cat > "$dir/cert.conf" <<CONF
[req]
distinguished_name = name
x509_extensions = use
prompt = no
[name]
CN = $name
[use]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CONF
password=$(/usr/bin/openssl rand -hex 24)
/usr/bin/openssl req -x509 -newkey rsa:2048 -sha256 -nodes -days 3650 -config "$dir/cert.conf" -keyout "$dir/key.pem" -out "$dir/cert.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -name "$name" -inkey "$dir/key.pem" -in "$dir/cert.pem" -out "$dir/cert.p12" -passout "pass:$password"
security import "$dir/cert.p12" -k "$keychain" -P "$password" -T /usr/bin/codesign -x >/dev/null
echo "Added \"$name\" to your login keychain."
