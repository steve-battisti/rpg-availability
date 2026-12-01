# Supabase setup

Project: **`nwiszvzmvhygwxnqqgtz`** — https://nwiszvzmvhygwxnqqgtz.supabase.co

**Status: all three migrations applied and verified against the live project
(2026-12-01).** All 11 checks in `npm run verify:supabase` pass: anonymous
sign-in is on, the roster seeded, RLS denies writing an unclaimed member's
calendar and denies claiming a member directly, `claim_attempts` is unreadable by
clients, CORS allows every header the browser sends, `claim-member` rejects both
a wrong passcode and an unknown member, `ping()` is callable with the anon key,
and `heartbeat` is not readable directly.

**What those 11 checks do not cover: whether Cloudflare is actually calling
`ping()` on schedule.** They prove the function works when *something* calls it.
Only `heartbeat.pinged_at` drifting no more than a day old proves the cron is
alive — `TestScript.md` T10.

Re-run that check any time the schema or the function changes:

```bash
npm run verify:supabase
```

One check is optional: realtime delivery needs a service-role key to write a row
the anonymous session can then observe. It is skipped, loudly, without one:

```bash
SUPABASE_SERVICE_ROLE_KEY=... npm run verify:supabase
```

Worth running after any migration. Adding a table to the `supabase_realtime`
publication is easy to forget, and a subscription to an unpublished table
succeeds and then stays silent forever.

## Setup

Log in once, so the CLI has a token:

```bash
npx supabase login
```

Then run everything else in one go, with the real passcode in place of `1234`:

```bash
./scripts/setup-supabase.sh 1234
```

That links the project, pushes the schema, enables anonymous sign-ins, salts and
hashes the passcode into an edge function secret, and deploys `claim-member`. It
is idempotent — safe to re-run.

The passcode never leaves the machine you run it on. Only a salted SHA-256 is
stored, and neither the hash nor the salt reaches the browser.

Last step, by hand: put the anon key in `.env.local` from
Project Settings → API → **anon public**.

## Keeping the project awake

A Free-plan project is paused after about a week of inactivity, and this band
goes quiet for longer than that routinely. A paused project keeps its data and
can be restored from the dashboard for roughly a year, but the site is dark
until someone does — so a Cloudflare Worker pings it once a day instead.

Migration `0003_heartbeat.sql` adds the target: a one-row `heartbeat` table with
RLS on and no policies, plus `public.ping()`, a SECURITY DEFINER function that
moves its timestamp. The Worker calls that function with the **anon key** and
holds nothing else, so it is no more privileged than the browser bundle.

Push the migration — **`--remote` is required**, or the CLI targets a local
Docker stack and dies with `ECONNREFUSED` on `127.0.0.1:54322`. Don't re-run
`setup-supabase.sh` for this: it would also reset the passcode secret.

```bash
npx supabase db push --remote
```

If that says the project is not linked, link it first. Worktrees never inherit
the link, because `supabase/.temp/` is gitignored:

```bash
npx supabase link --project-ref nwiszvzmvhygwxnqqgtz
```

Then deploy the Worker, once:

```bash
cd worker/keepalive && npx wrangler secret put SUPABASE_ANON_KEY
```

The value is `VITE_SUPABASE_ANON_KEY` from `.env.local` — **not** the
`service_role` key, which bypasses every policy in this file and has no business
here. `.env.local` is gitignored, so a worktree will not have one; it lives in
the primary checkout. To avoid handling the value at all:

```bash
grep '^VITE_SUPABASE_ANON_KEY=' ../../.env.local | cut -d= -f2- | tr -d '\r\n' | npx wrangler secret put SUPABASE_ANON_KEY
```

`tr -d` is not decoration: `grep` emits a trailing newline, and a newline inside
an HTTP header value is not something you want to debug. Prefer this to pasting.
The key is ~208 characters, and a truncated paste at the prompt fails in a way
that looks nothing like a truncated paste — see below.

**Wrangler will say the Worker does not exist and offer to create it. Say yes.**
`secret put` runs before the first deploy, so there is nothing yet for the secret
to attach to; it creates an empty Worker under the same name the deploy then
fills in. Nothing is stranded.

```bash
npm run deploy:keepalive
```

Save the URL that prints — it is the on-demand ping, and the only way to test
this without waiting for 07:00 UTC.

`heartbeat.pinged_at` doubles as the answer to "is the cron still running?" —
visible in Table editor without `wrangler tail`. Note that
`npm run verify:supabase` calls `ping()` too, so check that timestamp *before*
running the verifier, not after (`TestScript.md` T10).

If the Worker answers `failed — HTTP 401 {"message":"Invalid API key"}`, the
stored secret is wrong — not the deploy, not the migration. That response proves
the Worker is running and reaching Supabase; only the key is bad. Re-run the
`secret put` above. **A secret change takes effect on its own; there is no need
to redeploy.**

Two things that look like bugs and are not:

- `GET /rest/v1/rpc/ping` returns 404. `ping()` is VOLATILE, so PostgREST only
  exposes it over POST. The Worker posts.
- `select` on `heartbeat` returns no rows for every client. That is the point:
  the only way in is `ping()`, which can reach one row and carries no app data.

**Not GitHub Actions.** GitHub disables scheduled workflows after 60 days of
repository inactivity — the exact failure mode being defended against, and it
happens silently. A keep-alive that switches itself off when the repo goes quiet
is worse than none, because it still looks like it is working.

## How the permission model actually works

The browser holds an **anonymous** Supabase session. It is durable — this is the
"name in a cookie" the band asked for — but on its own it grants nothing.

Entering the band passcode calls `claim-member`, which verifies the passcode
**server-side** and writes that session's uid onto a row in `members`. From then
on, RLS compares `auth.uid()` to `members.claimed_by` on every write. A member
can write their own dates; the admin can write anyone's.

Two things follow that are easy to get wrong later:

- **Never check the passcode in the browser.** The bundle is public and the anon
  key ships inside it. A client-side check can be skipped by anyone who opens
  devtools, so it protects nothing and creates the false impression that it does.
- **Never add a client write policy on `members`.** There is deliberately none.
  If one appears, any anonymous session can claim any member, and the whole model
  collapses. `src/data/seed.test.ts` fails if one is added.

## The passcode is a speed bump, honestly described

Four digits is 10,000 guesses. The defences are: the function refuses after 8
failed attempts in 15 minutes, the URL is unlisted, and there are six known
users. That is proportionate for a band calendar and it is not proportionate for
anything else. The rate limit keys on the anonymous session id, which a
determined attacker can churn — tighten it to IP if it is ever actually abused.
