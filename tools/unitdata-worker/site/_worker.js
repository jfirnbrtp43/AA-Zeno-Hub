// Unit stats shared between hubs: POST /units saves what a match showed, GET /units returns everything.
// On Pages, not a plain Worker: a workers.dev address would show the account name in the public hub.
// Anyone can write here (the hub is public): the shape is strict, a sender has one vote per unit, and the value most senders agree on is served
// (the first one on a tie). Each hub also trusts its own finds and the game's base stats first.
const KINDS = new Set(["single", "global", "full_aoe", "cone", "straight", "target_aoe_circ"]);
const MAX_BODY = 200_000;
const MAX_LEVELS = 6_000; // characters of one unit
const MAX_PER_SENDER = 700; // the game has about 600 units
const MAX_ROWS = 20_000;

const num = (v, max = 1e12) => (typeof v === "number" && Number.isFinite(v) && v >= 0 && v <= max ? v : undefined);
const list = (v, max) => (Array.isArray(v) && v.length <= max ? v : undefined);

function hits(v) {
  const out = [];
  for (const h of list(v, 40) ?? []) {
    const weight = num(h?.weight, 1e6);
    if (weight === undefined) return undefined;
    out.push({ weight, kind: typeof h.kind === "string" && KINDS.has(h.kind) ? h.kind : undefined, size: num(h.size, 1e4) });
  }
  return out;
}

// The cleaned stages of one unit, or undefined. Unknown fields are dropped.
export function clean(levels) {
  if (!list(levels, 30)?.length) return undefined;
  const out = [];
  for (const s of levels) {
    const damage = num(s?.damage), cooldown = num(s?.attack_cooldown, 1e6), range = num(s?.range, 1e4), h = hits(s?.hits);
    if (damage === undefined || cooldown === undefined || range === undefined || !h) return undefined;
    const stage = { cost: num(s.cost), damage, attack_cooldown: cooldown, range, hits: h };
    if (s.extras !== undefined) {
      stage.extras = [];
      for (const e of list(s.extras, 20) ?? []) {
        const eh = hits(e?.hits);
        if (!eh) return undefined;
        stage.extras.push({ range: num(e.range, 1e4), hits: eh });
      }
    }
    out.push(stage);
  }
  return out.at(-1).hits.length ? out : undefined;
}

// A salted hash, so no address is stored. IPv6 counts per /48: one home holds many addresses.
async function senderOf(request, env) {
  if (!env.SALT) throw new Error("SALT is not set");
  const ip = request.headers.get("cf-connecting-ip") ?? "none";
  const net = ip.includes(":") ? ip.split(":").slice(0, 3).join(":") : ip;
  const hash = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(env.SALT + net));
  return [...new Uint8Array(hash).slice(0, 12)].map((x) => x.toString(16).padStart(2, "0")).join("");
}

async function readCapped(request) {
  const chunks = [];
  let size = 0;
  for await (const chunk of request.body ?? []) {
    size += chunk.byteLength;
    if (size > MAX_BODY) return undefined;
    chunks.push(chunk);
  }
  return new Blob(chunks).text();
}

// The value with the most votes per unit, the first one on a tie. Losing values stay in the database.
// The limit bounds the download; junk ids have the fewest votes and are the newest, so they drop out first.
const WINNERS = `SELECT id, levels FROM (
  SELECT id, levels, count(*) AS votes, min(first) AS since, row_number() OVER (PARTITION BY id ORDER BY count(*) DESC, min(first)) AS place FROM votes GROUP BY id, levels
) WHERE place = 1 ORDER BY votes DESC, since LIMIT 1500`;

export default {
  async fetch(request, env, ctx) {
    if (new URL(request.url).pathname !== "/units") return new Response("not found", { status: 404 });
    try {
      if (request.method === "GET") {
        // Kept at the edge for 5 minutes, so many readers cost one read of the table.
        const key = new URL("/units", request.url).href; // without the query, which would skip the cache
        const hit = await caches.default.match(key);
        if (hit) return hit;
        const { results } = await env.DB.prepare(WINNERS).all();
        const body = "{" + results.map((r) => JSON.stringify(r.id) + ":" + r.levels).join(",") + "}";
        const res = new Response(body, { headers: { "content-type": "application/json", "cache-control": "public, max-age=300" } });
        ctx.waitUntil(caches.default.put(key, res.clone()));
        return res;
      }
      if (request.method !== "POST") return new Response("method not allowed", { status: 405 });
      const text = await readCapped(request);
      if (text === undefined) return new Response("too large", { status: 413 });
      let units;
      try {
        units = JSON.parse(text);
      } catch {
        return new Response("bad json", { status: 400 });
      }
      if (!units || typeof units !== "object" || Array.isArray(units)) return new Response("bad shape", { status: 400 });
      const rows = Object.entries(units).slice(0, 40).flatMap(([id, levels]) => {
        const ok = /^[a-z0-9_]{2,60}$/.test(id) && clean(levels);
        const text = ok && JSON.stringify(ok);
        return text && text.length <= MAX_LEVELS ? [[id, text]] : [];
      });
      if (rows.length) {
        const sender = await senderOf(request, env);
        const total = await env.DB.prepare("SELECT count(*) AS n FROM votes").first("n");
        // The sender's limit is inside the write, so parallel posts cannot pass it. Changing an own vote always works.
        const save = env.DB.prepare(
          `INSERT INTO votes (sender, id, levels, first) SELECT ?1, ?2, ?3, unixepoch()
           WHERE EXISTS (SELECT 1 FROM votes WHERE sender = ?1 AND id = ?2)
              OR (${total < MAX_ROWS ? 1 : 0} AND (SELECT count(*) FROM votes WHERE sender = ?1) < ${MAX_PER_SENDER})
           ON CONFLICT (sender, id) DO UPDATE SET levels = excluded.levels, first = excluded.first WHERE levels <> excluded.levels`,
        );
        const have = env.DB.prepare("SELECT count(*) AS n FROM votes WHERE sender = ?1 AND id = ?2");
        const done = await env.DB.batch(rows.flatMap((r) => [save.bind(sender, ...r), have.bind(sender, r[0])]));
        // Not 200, so the hub does not mark refused units as sent.
        if (done.some((d, i) => i % 2 === 1 && d.results[0].n === 0)) return new Response("full", { status: 507 });
      }
      return Response.json({ saved: rows.length });
    } catch (e) {
      console.error(JSON.stringify({ error: String(e) }));
      return new Response("error", { status: 500 });
    }
  },
};
