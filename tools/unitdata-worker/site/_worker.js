// Unit stats shared between hubs: POST /units saves what a match showed, GET /units returns everything.
// On Pages, not a plain Worker: a workers.dev address would show the account name in the public hub.
// Anyone can write here (the hub is public), so the shape is strict, and each hub trusts its own finds and the game's base stats first.
const KINDS = new Set(["single", "global", "full_aoe", "cone", "straight", "target_aoe_circ"]);
const MAX_BODY = 200_000;
const MAX_ROWS = 2000; // shortcut: no per-sender limit, add a rate limit when somebody floods it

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

export default {
  async fetch(request, env) {
    if (new URL(request.url).pathname !== "/units") return new Response("not found", { status: 404 });
    try {
      if (request.method === "GET") {
        const { results } = await env.DB.prepare("SELECT id, levels FROM units ORDER BY id").all();
        const body = "{" + results.map((r) => JSON.stringify(r.id) + ":" + r.levels).join(",") + "}";
        return new Response(body, { headers: { "content-type": "application/json", "cache-control": "public, max-age=300" } });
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
        return ok ? [[id, JSON.stringify(ok)]] : [];
      });
      if (rows.length) {
        // An unchanged unit writes nothing; a new id is refused once the table is full.
        const save = env.DB.prepare(
          `INSERT INTO units (id, levels, updated) SELECT ?1, ?2, unixepoch()
           WHERE EXISTS (SELECT 1 FROM units WHERE id = ?1) OR (SELECT count(*) FROM units) < ${MAX_ROWS}
           ON CONFLICT (id) DO UPDATE SET levels = excluded.levels, updated = excluded.updated WHERE levels <> excluded.levels`,
        );
        await env.DB.batch(rows.map((r) => save.bind(...r)));
      }
      return Response.json({ saved: rows.length });
    } catch (e) {
      console.error(JSON.stringify({ error: String(e) }));
      return new Response("error", { status: 500 });
    }
  },
};
