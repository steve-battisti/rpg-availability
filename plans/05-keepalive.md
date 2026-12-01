# Plan 05 — Keep the Supabase project awake

Supabase pauses a Free-plan project after about a week of inactivity. A band
calendar is exactly the shape of app that trips that: six people who check it
when a gig is being booked and then not for a month. When it pauses, the site
goes dark until someone opens the dashboard and clicks restore.

The fix is a Cloudflare Worker on a cron trigger that touches the database once
a day. Not a plan change, and not a migration off Supabase — this app leans on
four separate Supabase features (RLS as the whole permission model, anonymous
auth as identity, an edge function holding the passcode hash, and realtime), so
switching providers means rewriting the permission model to dodge a cron job.

## Why not GitHub Actions

GitHub disables scheduled workflows after 60 days of repository **inactivity**,
which is precisely the failure mode being defended against here, and it does it
silently. A keep-alive that switches itself off when the repo goes quiet is
worse than none, because it looks like it is working. Cloudflare Workers have
no such rule, and the deploy already goes through Cloudflare.

## How the ping is privileged

The obvious implementation — sign in anonymously, select a row — creates a new
`auth.users` row every single day and never cleans them up. So instead:

- `heartbeat` is a one-row table with RLS on and **no policies**, so no client
  can read or write it directly.
- `public.ping()` is `SECURITY DEFINER`, so it updates that one row as the
  function owner. Execute is revoked from `public` and granted to `anon` and
  `authenticated` explicitly.
- The Worker calls it with the **anon key**, which is already public and ships
  in the browser bundle. The Worker holds no secret that the website does not.

`heartbeat.pinged_at` is therefore also the answer to "is the cron still
running?" — readable in the dashboard's table editor without `wrangler tail`.

`ping()` is `volatile`, so PostgREST only exposes it over POST. A GET returns
404 and that is correct, not a bug.

## Tasks

- [x] `supabase/migrations/0003_heartbeat.sql` — the table, `ping()`, grants
- [x] `worker/keepalive/src/index.ts` — `scheduled` handler plus a `fetch`
      handler so the ping can be fired by hand from a browser
- [x] `worker/keepalive/wrangler.toml` — daily cron, project URL as a var
- [x] `worker/keepalive/tsconfig.json` + `npm run typecheck:worker`
- [x] `npm run deploy:keepalive`
- [x] `scripts/verify-supabase.mjs` — a ninth check: `ping()` works with the
      anon key, and `heartbeat` stays unreadable directly
- [x] `supabase/README.md` — setup step for the Worker secret
- [x] `TestScript.md` — the human case is "has it pinged in the last day?"

## Review — 2026-11-30

Written and checked as far as this machine allows. `npm run typecheck` clean
(now covers the Worker too), **193 tests** green, and
`wrangler deploy --dry-run` bundles the Worker and accepts the cron trigger.

### Verified against the live project — 2026-12-01

| Claim | State |
|---|---|
| The Worker bundles, config and cron parse | verified — `wrangler deploy --dry-run` |
| Whole project typechecks, tests pass | verified — 193/193 |
| `0003_heartbeat.sql` runs | **verified** — pushed, 11/11 in `verify:supabase` |
| `ping()` is callable with the anon key | **verified** — check 10, timestamp moved |
| `heartbeat` stays unreadable | **verified** — check 11 |
| The cron actually fires daily | **still unverified** — see below |

The SQL could not be run locally while this was written (Docker is installed on
this machine but the daemon is unreachable from WSL), so it went out read-but-not-
run. It ran clean on the first push.

### Still owed

The `fetch` path is verified live (2026-12-01 17:20 UTC): two calls to the
Worker's URL returned HTTP 200 with timestamps 0.2s apart, so the write is real
and not a cached response. That exercises deploy, secret, Supabase reachability
and `ping()` in one go.

**It does not exercise the cron.** `scheduled` and `fetch` are separate handlers
behind separate Cloudflare registrations; a Worker can serve its URL perfectly
while having no cron attached at all. The first scheduled run is 07:00 UTC on
2026-12-02. Confirm it the way `TestScript.md` T10 says: read `heartbeat.pinged_at`
in the table editor *before* running anything that calls `ping()` — both the
verifier and the Worker URL overwrite the evidence.

Nothing alerts if the cron silently stops. If it dies in March the first symptom
is the site being down in April. That is an accepted trade for a band calendar,
but it is a call, not an oversight.

Cosmetic, unfixed: the Worker echoes PostgREST's raw JSON, so the timestamp
comes back quoted — `ok — heartbeat.pinged_at = "2026-12-01T17:20:19.93998+00:00"`.
Harmless, and not worth a redeploy on its own.

### One judgement worth recording

The first design had the Worker sign in anonymously and select a row — no
migration needed. It was rejected because it would leave a dead `auth.users` row
behind on every run, 365 a year, with nothing to clean them up. Trading a
migration for that was the right way round; a keep-alive that slowly fills the
auth table is a second problem wearing the first one's clothes.
