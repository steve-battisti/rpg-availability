#!/usr/bin/env bash
#
# One-shot remote setup for the Red Planet Groove Supabase project.
#
#   ./scripts/setup-supabase.sh <4-digit-passcode>
#
# Idempotent: safe to re-run. Requires `npx supabase login` to have been done
# once (or SUPABASE_ACCESS_TOKEN in the environment).
#
# The passcode never leaves this machine. Only a salted SHA-256 of it is stored
# as an edge function secret, and neither the hash nor the salt reaches the
# browser.

set -euo pipefail

PROJECT_REF="nwiszvzmvhygwxnqqgtz"
PASSCODE="${1:-}"

if [[ -z "$PASSCODE" ]]; then
  echo "usage: $0 <passcode>" >&2
  exit 64
fi

echo "==> Linking project $PROJECT_REF"
npx supabase link --project-ref "$PROJECT_REF"

echo "==> Pushing schema and RLS policies"
# --remote is load-bearing. The CLI used to default `db push` to the linked
# project; by 3.x it defaults to a *local* Docker stack and fails with
# ECONNREFUSED on 127.0.0.1:54322 if one is not running. The sibling commands
# below (config push, secrets set, functions deploy) are remote-only and need
# no flag, which is exactly why this one is easy to miss.
npx supabase db push --remote

echo "==> Enabling anonymous sign-ins"
# The identity model is anonymous sessions; nothing works without this.
npx supabase config push || {
  echo "!! config push failed — enable it by hand:" >&2
  echo "   Authentication -> Providers -> Anonymous" >&2
}

echo "==> Setting the passcode secret"
SALT="$(openssl rand -hex 16)"
HASH="$(printf '%s' "${PASSCODE}${SALT}" | sha256sum | cut -d' ' -f1)"
npx supabase secrets set \
  "BAND_PASSCODE_SALT=${SALT}" \
  "BAND_PASSCODE_SHA256=${HASH}"

echo "==> Deploying the claim-member function"
npx supabase functions deploy claim-member

echo
echo "Done. Remaining manual step: put the anon key in .env.local"
echo "  Project Settings -> API -> anon public"
