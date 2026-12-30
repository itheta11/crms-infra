#!/usr/bin/env bash
# RECONSTRUCTED: original lines 1-9 were not photographed.
# Generate a private key and a certificate signing request (CSR) for the certificates on the shared ALB.
# Send the .csr to the corporate certificate service (CMS); import the signed certificate into ACM and
# put its ARN in terraform/platform (acm_certificate_arns).
#
# One certificate per zone: a wildcard is not used, so every host is listed as a SAN.
# A new host means a new CSR and a new certificate.
#
# Two zones, two certificates (both SNI on the shared ALB, acm_certificate_arns):
#   platform      user-facing apps      CN example.internal      (default)
#   platform-ui platform / operator UIs CN platform.example.internal
#
# Output goes OUTSIDE the repo (default ~/certs/<CN>); the .key is a secret.
#   ./scripts/generate-csr.sh [platform|platform-ui] [out_dir]
#   ./scripts/generate-csr.sh [out_dir]                    (= platform, backwards compatible)
set -euo pipefail

ZONE=platform
if [[ "${1:-}" == platform || "${1:-}" == platform-ui ]]; then ZONE=$1; shift; fi

YOUR_DEPT_NAME="CRMS" # non-mandatory OU, ownership reference
case "$ZONE" in
  platform)
    YOUR_FQDN="example.internal"
    APPS=(app-onboarding sample-store dbx skills sample-signin data-catalogue)
    ;;
  platform-ui)
    # Platform UIs (gitops/charts/platform-gateway platformRoutes) + tenants with `domain: platform`.
    # Add future platform hosts NOW: every change means a new CMS request.
    YOUR_FQDN="platform.example.internal"
    APPS=(argocd grafana sample-curator status)
    ;;
esac

YOUR_SANS="DNS:${YOUR_FQDN}"
for a in "${APPS[@]}"; do YOUR_SANS+=",DNS:${a}.${YOUR_FQDN}"; done

OUT="${1:-$HOME/certs/$YOUR_FQDN}"
mkdir -p "$OUT" && chmod 700 "$OUT"
cd "$OUT"
[[ -e "${YOUR_FQDN}.key" ]] && { echo "${OUT}/${YOUR_FQDN}.key already exists - refusing to overwrite"; exit 1; }

umask 077
# PLACEHOLDER: replace C, ST, L and O with the details of your organisation.
openssl req -new -newkey rsa:2048 -nodes -out "${YOUR_FQDN}.csr" -keyout "${YOUR_FQDN}.key" \
  -subj "/C=XX/ST=Your State/L=Your City/O=Your Organisation/OU=${YOUR_DEPT_NAME}/CN=${YOUR_FQDN}" \
  -addext "subjectAltName=${YOUR_SANS}"
chmod 600 "${YOUR_FQDN}.key"; chmod 644 "${YOUR_FQDN}.csr"

openssl req -in "${YOUR_FQDN}.csr" -noout -verify
openssl req -in "${YOUR_FQDN}.csr" -noout -text | grep -E "Subject:|Public-Key|Signature Algorithm|DNS:" | sort -u
echo "CSR: ${OUT}/${YOUR_FQDN}.csr   KEY (secret): ${OUT}/${YOUR_FQDN}.key"
