# Lessons

Patterns captured after a correction from Steve. Add an entry only when a
correction revealed a *repeatable* pattern — volume here costs attention at
every session start.

## A Node check does not prove a browser works — 2026-08-27

`npm run verify:supabase` passed 8/8 against the live project while the app was
broken for every real user. The claim endpoint's CORS config allowed
`authorization, content-type`, but supabase-js also sends `x-client-info` and
`apikey`. A browser's preflight was rejected, so the request never left the page.
Node does no preflight, so every check passed.

**Rule:** when a verification script exercises something a browser will call,
either drive it from a real browser or explicitly check the browser-only layer
(preflight, cookies, mixed content, storage). "It works from curl/Node" is not
evidence about a browser.

**Second rule, from the same bug:** never collapse "the request failed to leave
the browser" into a generic server error. The client mapped a missing HTTP status
to `server_error`, so the UI said "Something went wrong" for what was actually a
CORS block — pointing debugging at the server instead of the browser. Absent
status now maps to `unreachable` with its own message.

**Also:** the fastest diagnosis here came from the data, not the code. The
`claim_attempts` table had *no row at all* for the user's attempt — not even a
failure — which proved the function never ran and ruled out the entire
passcode/claim path in one query. Log the attempt, not just the outcome.

## A piped command cannot gate anything — 2026-08-27

Ran `npm test 2>&1 | tail -4 && npm run deploy`. Two tests failed and it deployed
anyway: in a pipeline the shell reports `tail`'s exit status, not the test
runner's, so `&&` saw success. The truncation also threw away the names of the
two failures, which then could not be reproduced.

**Rule:** never gate a consequential action on a piped command. Put the gate
inside the script instead — `npm run deploy` now runs `typecheck && test &&
build` before it uploads anything, so the chain cannot be bypassed by how it
happens to be invoked from a shell.

## A command committed into a script is a claim about a CLI version — 2026-11-30

Wrote `npx supabase db push` into the deploy steps for migration 0003. It failed
for Steve with `ECONNREFUSED 127.0.0.1:54322`: the Supabase CLI used to default
`db push` to the linked remote project, and by 3.x it defaults to a **local**
Docker stack. It now needs `--remote`.

The command was not invented — it was copied from `scripts/setup-supabase.sh`,
which was written in August and worked then. So the same break was already
sitting in the setup script, where it would have surfaced as "the one-shot setup
script is broken" at the worst possible moment.

**Rule:** before putting a third-party CLI invocation into a script, a plan or a
README, run its `--help` against the version actually installed. Copying the
convention from an existing in-repo script is *not* verification — it inherits
whatever that script's author assumed, including defaults that have since
flipped. The cost is one `--help`; the cost of skipping it is a broken command in
the one file someone reaches for when they are already stuck.

**Corollary:** when a flag turns out to be load-bearing, say *why* in a comment
next to it. Here, three sibling commands in the same script (`config push`,
`secrets set`, `functions deploy`) are remote-only and need no flag, so the one
that does need it reads like noise and invites a future cleanup that reintroduces
the bug.

## "Green here" is a claim about this worktree, not about the repo — 2026-12-01

Twice in one session, a handover step failed on Steve's machine while passing in
the worktree it was written in:

1. `npx supabase db push` — copied from a script written in August, broken by a
   CLI default that flipped to local since (see the entry above).
2. `npm run typecheck:worker` — added `@cloudflare/workers-types`, ran install,
   watched it pass, committed. It fails for anyone who pulls and does not
   `npm install`, with `TS2688: Cannot find type definition file`.

Both are the same mistake wearing different clothes: **the thing verified was
"it works in the state my shell happens to be in", and the thing handed over was
a command for a different machine.** A worktree is especially good at hiding
this, because it shares a repo but not `node_modules`, not `.env.local`, and not
the Supabase link in `supabase/.temp/`.

**Rule:** when a change adds a dependency, a config file, or a CLI step, the
handover note says what has to be *installed or linked* first, not just what to
run. For a new npm dependency that is always `npm install` — say so in the same
breath as the command, because the person running it just pulled and has no
reason to suspect their tree is stale.

**Cheap check before handing over a command:** ask what in this directory is not
in git. `node_modules/`, `.env.local`, `supabase/.temp/`, `.wrangler/`. If the
command depends on any of them, that dependency is part of the instruction.
