#!/bin/sh
# Enhanced security certificate generation script
#
# DERP_CERT_REUSE=false (default) issues a new certificate on every start.
# DERP_CERT_REUSE=true reuses /app/certs until fewer than 30 days remain.
#
# A new certificate changes certName in the derpmap (sha256-raw:<sha256 of the
# DER>), so this script always prints a greppable derp-cert-name= line.

# Set strict shell options for better error handling
set -eu

# Validate input parameters
if [ $# -ne 3 ]; then
    echo "Usage: $0 <cert_host> <cert_dir> <conf_file>" >&2
    exit 1
fi

CERT_HOST=$1
CERT_DIR=$2
CONF_FILE=$3

# Create cert directory with secure permissions
mkdir -p "$CERT_DIR" && chmod 700 "$CERT_DIR"

CRT="$CERT_DIR/$CERT_HOST.crt"
KEY="$CERT_DIR/$CERT_HOST.key"
REUSE=${DERP_CERT_REUSE:-false}

# Reuse only when the certificate still has at least 30 days left.
need_generate=true
if [ "$REUSE" = "true" ] && [ -s "$KEY" ] && [ -s "$CRT" ] \
   && openssl x509 -checkend $((30 * 24 * 60 * 60)) -noout -in "$CRT" 2>/dev/null; then
    need_generate=false
    echo "Reusing existing certificate for $CERT_HOST"
elif [ "$REUSE" = "true" ] && [ -s "$CRT" ]; then
    echo "Certificate for $CERT_HOST expires within 30 days, regenerating." >&2
fi

if [ "$need_generate" = "true" ]; then
    # Generate openssl configuration with enhanced security settings
    echo "[req]
distinguished_name = req_distinguished_name
req_extensions = req_ext
x509_extensions = v3_req
prompt = no

[req_distinguished_name]
countryName = XX
stateOrProvinceName = N/A
localityName = N/A
organizationName = Self-signed certificate
commonName = $CERT_HOST: Self-signed certificate

[req_ext]
subjectAltName = @alt_names
keyUsage = critical, digitalSignature, keyEncipherment
extendedKeyUsage = critical, serverAuth

[v3_req]
subjectAltName = @alt_names
keyUsage = critical, digitalSignature, keyEncipherment
extendedKeyUsage = critical, serverAuth
basicConstraints = CA:FALSE
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid:always,issuer:always

[alt_names]
DNS.1 = $CERT_HOST
IP.1 = $CERT_HOST
" > "$CONF_FILE"

    # Set secure permissions for config file
    chmod 600 "$CONF_FILE"

    # Generate certificate with highest security settings
    # - Using ECDSA with secp384r1 curve for strong encryption
    # - Using SHA-384 for secure hashing
    # - Setting certificate validity to 365 days (industry best practice)
    # - Removing passphrase for automated operation
    openssl req -x509 -nodes -days 365 -newkey ec -pkeyopt ec_paramgen_curve:secp384r1 \
        -keyout "$KEY" -out "$CRT" \
        -config "$CONF_FILE" -sha384

    # Set secure permissions for certificate files
    chmod 600 "$KEY"
    chmod 644 "$CRT"

    # Clean up temporary config file
    rm -f "$CONF_FILE"

    echo "Successfully generated self-signed certificate for $CERT_HOST"
fi

if [ ! -f "$KEY" ] || [ ! -f "$CRT" ]; then
    echo "Failed to generate certificate" >&2
    exit 1
fi

# Same value derper logs as CertName.
CERT_HASH=$(openssl x509 -in "$CRT" -outform der | sha256sum | cut -d' ' -f1)
echo "derp-cert-name=sha256-raw:$CERT_HASH"

echo "Certificate path: $CRT"
echo "Private key path: $KEY"
