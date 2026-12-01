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

### Not yet verified, and why

| Claim | State |
|---|---|
| The Worker bundles, config and cron parse | verified — `wrangler deploy --dry-run` |
| Whole project typechecks, tests pass | verified — 193/193 |
| `0003_heartbeat.sql` runs | **unverified** — needs a Postgres |
| `ping()` is callable with the anon key | **unverified** — check 9 |
| `heartbeat` stays unreadable | **unverified** — check 10 |
| The cron actually fires daily | **unverified** — needs a day |

Docker is installed on this machine but the daemon is not reachable from WSL, so
there was no way to run the migration against a real Postgres. The SQL has been
read for the things that actually bite — a `language sql` function whose body is
`update … returning` does return the scalar; RLS with no policies still lets a
SECURITY DEFINER function owned by `postgres` through; `revoke all … from public`
does not strip the owner — but *read* is not *ran*.

### Still owed

Two commands, in this order, and then check 9 and 10 go green:

```bash
npx supabase link --project-ref nwiszvzmvhygwxnqqgtz   # worktrees are never linked
```

```bash
npx supabase db push --remote
```

```bash
cd worker/keepalive && npx wrangler secret put SUPABASE_ANON_KEY && cd ../.. && npm run deploy:keepalive
```

Both need credentials this session does not have. `supabase/README.md` says
plainly that 0003 is unpushed, so the next session does not have to infer it.

### One judgement worth recording

The first design had the Worker sign in anonymously and select a row — no
migration needed. It was rejected because it would leave a dead `auth.users` row
behind on every run, 365 a year, with nothing to clean them up. Trading a
migration for that was the right way round; a keep-alive that slowly fills the
auth table is a second problem wearing the first one's clothes.
