-- Keep-alive target for the Cloudflare cron Worker (see plans/05-keepalive.md).
--
-- A Free-plan project is paused after roughly a week of inactivity, and a band
-- calendar goes quiet for longer than that all the time. Something has to touch
-- the database on a schedule.
--
-- The naive way is for the pinger to sign in anonymously and select a row. That
-- leaves a dead `auth.users` row behind every time it runs — 365 a year, with
-- nothing to clean them up. So the ping is a SECURITY DEFINER function instead:
-- no session, no new user, and one row written rather than read, so "it ran" is
-- a fact recorded in the database rather than an inference from a 200.

create table heartbeat (
  id        smallint primary key default 1,
  pinged_at timestamptz not null default now(),
  -- One row, forever. This table is a single timestamp with a lock on it.
  constraint heartbeat_is_one_row check (id = 1)
);

comment on table heartbeat is
  'Liveness only, no app data. public.ping() updates row 1; heartbeat.pinged_at answers "is the keep-alive cron still running?".';

insert into heartbeat (id) values (1);

-- RLS on with *no policies at all*, matching `claim_attempts` in 0001: the
-- table is denied to every client, and the only way in is the function below.
alter table heartbeat enable row level security;

-- --------------------------------------------------------------- ping -----

-- VOLATILE, so PostgREST exposes it over POST only. A GET to /rest/v1/rpc/ping
-- returning 404 is the contract working, not a misconfiguration.
create or replace function public.ping()
returns timestamptz
language sql
volatile
security definer
set search_path = public
as $$
  update heartbeat set pinged_at = now() where id = 1 returning pinged_at
$$;

comment on function public.ping() is
  'Keep-alive. Touches heartbeat row 1 and returns the new timestamp. Safe to call from anywhere: it can reach exactly one row and carries no data.';

-- Postgres grants EXECUTE on new functions to PUBLIC by default. Say who may
-- call this one out loud, so the blast radius of a SECURITY DEFINER function is
-- visible in the migration that creates it rather than inherited silently.
revoke all on function public.ping() from public;
-- service_role is included because it bypasses RLS anyway; withholding it
-- would only make a future maintenance script fail confusingly.
grant execute on function public.ping() to anon, authenticated, service_role;
