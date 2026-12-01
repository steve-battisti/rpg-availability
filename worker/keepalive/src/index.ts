/**
 * Keeps the Supabase project from being paused for inactivity.
 *
 * Supabase pauses a Free-plan project after about a week of no activity, and
 * this band checks the calendar in bursts around a booking and then not at all
 * for a month. Once a day this Worker calls `public.ping()`, which writes one
 * row. See plans/05-keepalive.md for why it is a Worker and not a GitHub
 * Actions schedule.
 *
 * It holds no secret the website does not already ship: the anon key is public
 * by design, and `ping()` can reach exactly one row of one table that carries
 * no app data. Every real permission in this app is an RLS policy.
 */

export interface Env {
  /** e.g. https://<project-ref>.supabase.co — set in wrangler.toml. */
  SUPABASE_URL: string;
  /** The public anon key. `wrangler secret put SUPABASE_ANON_KEY`. */
  SUPABASE_ANON_KEY: string;
}

interface PingResult {
  ok: boolean;
  status: number;
  /** The new `pinged_at` on success, or the error body on failure. */
  detail: string;
}

/**
 * Call `public.ping()` over PostgREST.
 *
 * POST, not GET: the function is VOLATILE, so PostgREST refuses to expose it
 * over GET. A 404 here almost always means migration 0003 has not been pushed.
 */
async function ping(env: Env): Promise<PingResult> {
  const response = await fetch(`${env.SUPABASE_URL}/rest/v1/rpc/ping`, {
    method: 'POST',
    headers: {
      apikey: env.SUPABASE_ANON_KEY,
      authorization: `Bearer ${env.SUPABASE_ANON_KEY}`,
      'content-type': 'application/json',
    },
    body: '{}',
    // Without this a hung connection would hold the invocation open until the
    // platform kills it, and the dashboard would show a timeout rather than
    // whatever Supabase was actually doing.
    signal: AbortSignal.timeout(10_000),
  });

  const body = (await response.text()).trim();
  return { ok: response.ok, status: response.status, detail: body.slice(0, 300) };
}

export default {
  async scheduled(_controller, env: Env): Promise<void> {
    const result = await ping(env);

    // Throwing is the only way a cron invocation is recorded as failed, which
    // is what makes the Cloudflare dashboard's cron log worth looking at. A
    // handler that swallowed the error would report a week of green runs while
    // the project paused underneath it.
    if (!result.ok) {
      throw new Error(`keep-alive ping failed: HTTP ${result.status} ${result.detail}`);
    }

    console.log(`keep-alive ok: heartbeat.pinged_at = ${result.detail}`);
  },

  /**
   * The same ping, on demand, so "is this thing working?" does not require
   * `wrangler tail` and a day's wait. Public, which costs nothing: anyone
   * holding the bundle's anon key could call `ping()` directly, and it can only
   * ever move one timestamp.
   */
  async fetch(_request, env: Env): Promise<Response> {
    const result = await ping(env);
    const text = result.ok
      ? `ok — heartbeat.pinged_at = ${result.detail}\n`
      : `failed — HTTP ${result.status} ${result.detail}\n`;

    return new Response(text, {
      status: result.ok ? 200 : 502,
      headers: { 'content-type': 'text/plain; charset=utf-8' },
    });
  },
} satisfies ExportedHandler<Env>;
