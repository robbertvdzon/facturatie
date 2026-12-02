#!/usr/bin/env bash
# Maakt van secrets.env de twee SealedSecrets in deploy/base: de app-geheimen en de
# databaseverbinding. Alleen de versleutelde vorm komt in git.
set -euo pipefail

DEPLOY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="${FACT_SEAL_SOURCE:-${DEPLOY_DIR}/../secrets.env}"
# Het publieke sealed-secrets-certificaat leeft in robberts-infrastructure (sibling-repo).
CERT="${DEPLOY_DIR}/../../robberts-infrastructure/manifests/cluster-bootstrap/cluster-cert.pem"
NAMESPACE=facturatie

command -v kubeseal >/dev/null 2>&1 || { echo "Error: kubeseal niet gevonden in PATH." >&2; exit 1; }
[[ -f "$SRC" ]] || { echo "Error: $SRC bestaat niet (zie secrets.example.env)." >&2; exit 1; }
[[ -f "$CERT" ]] || { echo "Error: $CERT bestaat niet; verwacht robberts-infrastructure naast deze repo." >&2; exit 1; }

value() { grep -E "^$1=" "$SRC" | head -1 | cut -d= -f2- | sed -e 's/^"//' -e 's/"$//' || true; }

# seal <secretnaam> <uitvoerbestand> <key=value>...
seal() {
  local name="$1" out="$2"
  shift 2
  local tmp
  tmp="$(mktemp)"
  {
    printf 'apiVersion: v1\nkind: Secret\nmetadata:\n  name: %s\n  namespace: %s\ntype: Opaque\nstringData:\n' "$name" "$NAMESPACE"
    for pair in "$@"; do printf '  %s: |-\n    %s\n' "${pair%%=*}" "${pair#*=}"; done
  } > "$tmp"
  kubeseal --cert "$CERT" -o yaml < "$tmp" > "$out"
  rm -f "$tmp"
  echo "[seal] $out ($# keys)" >&2
}

app=()
for key in FACT_GOOGLE_CLIENT_ID FACT_REMEMBER_SECRET FACT_ALLOWED_EMAILS FACT_SERVICE_TOKEN \
           FACT_SMTP_HOST FACT_SMTP_PORT FACT_SMTP_USERNAME FACT_SMTP_PASSWORD FACT_MAIL_FROM; do
  v="$(value "$key")"
  if [[ -n "$v" ]]; then app+=("$key=$v"); fi
done
seal facturatie-secrets "${DEPLOY_DIR}/base/sealed-secret-facturatie.yaml" "${app[@]}"

db="$(value FACT_DB_NAME)"
password="$(value FACT_DB_PASSWORD)"
[[ -n "$db" && -n "$password" ]] || { echo "Error: FACT_DB_NAME/FACT_DB_PASSWORD ontbreken." >&2; exit 1; }
seal central-postgres "${DEPLOY_DIR}/base/sealed-central-postgres.yaml" \
  "url=jdbc:postgresql://postgres.postgres-production.svc:5432/${db}?sslmode=verify-full&sslrootcert=/etc/postgres-ca/ca.crt" \
  "username=${db}" "password=${password}"
