// Winter Town Police bot. Secrets live only in Supabase (DISCORD_BOT_TOKEN).
const E = (k) => Deno.env.get(k) || "";
const URL_ = E("SUPABASE_URL");
let KEY = E("SUPABASE_SERVICE_ROLE_KEY");
if (!KEY) { try { const k = JSON.parse(E("SUPABASE_SECRET_KEYS")); KEY = k.default || Object.values(k)[0]; } catch { /* none */ } }
const TOKEN = () => E("DISCORD_BOT_TOKEN").trim().replace(/^Bot\s+/i, "");
const CORS = { "Access-Control-Allow-Origin": "https://ajfps25-dev.github.io", "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type", "Access-Control-Allow-Methods": "POST, OPTIONS" };
const out = (b, status = 200) => new Response(JSON.stringify(b), { status, headers: { ...CORS, "Content-Type": "application/json" } });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function sb(path, method = "GET", body = undefined, prefer = "") {
  const h = { apikey: KEY, "Content-Type": "application/json" };
  if (!KEY.startsWith("sb_")) h.Authorization = "Bearer " + KEY;
  if (prefer) h.Prefer = prefer;
  const r = await fetch(URL_ + "/rest/v1/" + path, { method, headers: h, body: body === undefined ? undefined : JSON.stringify(body) });
  const t = await r.text();
  if (!r.ok) throw new Error("db " + r.status + " " + t.slice(0, 200));
  return t ? JSON.parse(t) : null;
}
async function dc(path, method = "GET", body = undefined, reason = "") {
  for (let i = 0; ; i++) {
    const h = { Authorization: "Bot " + TOKEN(), "User-Agent": "DiscordBot (https://ajfps25-dev.github.io/winter-town-police, 1.0)" };
    if (body !== undefined) h["Content-Type"] = "application/json";
    if (reason) h["X-Audit-Log-Reason"] = encodeURIComponent(reason).slice(0, 500);
    const r = await fetch("https://discord.com/api/v10" + path, { method, headers: h, body: body === undefined ? undefined : JSON.stringify(body) });
    const t = await r.text(); let j = null; try { j = t ? JSON.parse(t) : null; } catch { /* html */ }
    if (r.status === 429 && i < 4) { await sleep(Math.min(8, Number(j?.retry_after) || 1) * 1000 + 100); continue; }
    return { ok: r.ok, status: r.status, body: j, code: j?.code };
  }
}
const why = (r) => r.status === 401 ? "التوكن غلط أو ناقص" : r.status === 403 ? "البوت ما عنده صلاحية، أو رتبته تحت الرتبة المطلوبة" : r.status === 404 ? "ما لقيت الشخص أو الروم" : "خطأ من الديسكورد " + r.status;
const norm = (s) => String(s || "").normalize("NFKC").toLowerCase().replace(/[^\p{L}\p{N}]/gu, "");
const ADMIN = 8n;
// site name -> exact role wording used in the Winter Town Police server
const ALIAS = { "Honorary Captain": "Honorary Captains", "Commander SWAT": "S.W.A.T Commander", "D.Commander SWAT": "S.W.A.T Deputy", "Commander I.A": "Head Of I.A", "D.Commander I.A": "Deputy Head Of I.A", "I.A": "Internal Affairs (I.A)", "Dispatch": "Dispatch Wing", "Dispatch Manager": "Dispatch Commander", "Air Support": "Air Unit Wing", "Air Support Manager": "Air Unit Commander", "Interceptor": "Interceptor Wing", "Interceptor Manager": "Interceptor Commander", "Motorcycle": "Motorcycle Wing", "Motorcycle Manager": "Motorcycle Commander", "Wing Commander": "Wings Commnander", "Academy": "Police Academy (P.A)", "Head Of Academy": "Head Of P.A", "Deputy Head Of Academy": "Deputy Head Of P.A", "SWAT Manager": "S.W.A.T Commander" };
const config = async () => Object.fromEntries((await sb("bot_config?select=key,value")).map((x) => [x.key, x.value]));
const roleMap = async () => Object.fromEntries((await sb("role_map?select=name,role_id")).map((x) => [x.name, x.role_id]));

async function link(mid) { if (!mid) return null; const r = await sb("discord_links?select=discord_id&mid=eq." + mid); return r[0]?.discord_id || null; }

async function runMsg(j, cfg, map) {
  const ch = cfg[j.room]; if (!ch) return { state: "failed", error: "الروم مو محدد", tries: 6 };
  const d = j.data, id = await link(j.mid), val = j.room === "decision" ? String(d.val).replace(/ Wing$/, "").split("، ").map((v) => map[v] ? `<@&${map[v]}>` : v).join("، ") : d.val;
  const safe = (s) => String(s).replace(/\s*\n\s*/g, " ");
  const content = [`> **Officer :** ${id ? `<@${id}>` : safe(d.who)}`, `> **${j.room === "warn" ? "Warning" : "Rank"} :** ${safe(val)}`, `> **Reason :** ${safe(d.reason)}`, `> **Issued By :** Internal Affairs (I.A) | ${safe(d.by)}`, ...(d.app ? [`> **Approved By :** ${safe(d.app)}`] : [])].join("\n").slice(0, 1900);
  const r = await dc(`/channels/${ch}/messages`, "POST", { content, allowed_mentions: { parse: [], users: id ? [id] : [] }, nonce: "job" + j.id, enforce_nonce: true });
  return r.ok ? { state: "done", channel_id: ch, msg_id: r.body.id, error: null } : { state: r.status >= 500 ? "busy" : "failed", error: why(r) };
}
async function runRoles(j, cfg, map) {
  if (cfg.roles !== "1") return { state: "done", error: "تعديل الرتب مقفل" };
  const id = j.data.did || await link(j.mid); if (!id) return { state: "failed", error: "ما له Discord ID", tries: 6 };
  const g = cfg.guild, m = await dc(`/guilds/${g}/members/${id}`); if (!m.ok) return { state: "failed", error: why(m) };
  const ids = (l) => [...new Set((l || []).map((n) => map[n]).filter(Boolean))];
  const keep = new Set(ids(j.data.keep)), has = new Set(m.body.roles), a = j.applied || { id, add: [], rem: [] }; let err = null;
  const missing = j.add_names.filter((n) => !map[n]);
  for (const r of ids(j.add_names)) if (!has.has(r)) { const x = await dc(`/guilds/${g}/members/${id}/roles/${r}`, "PUT", undefined, "قرار الشؤون"); if (x.ok) a.add.push(r); else err = why(x); }
  for (const r of ids(j.remove_names)) if (has.has(r) && !keep.has(r)) { const x = await dc(`/guilds/${g}/members/${id}/roles/${r}`, "DELETE", undefined, "قرار الشؤون"); if (x.ok) a.rem.push(r); else err = why(x); }
  return { state: err ? "failed" : "done", applied: a, error: err || (missing.length ? "رتب مو مربوطة: " + missing.join("، ") : null) };
}
async function runUndo(j, cfg) {
  let err = null;
  if (j.msg_id) { const r = await dc(`/channels/${j.channel_id}/messages/${j.msg_id}`, "DELETE"); if (!r.ok && r.status !== 404) err = why(r); }
  if (j.applied?.id) for (const [l, mt] of [[j.applied.add, "DELETE"], [j.applied.rem, "PUT"]]) for (const r of l) { const x = await dc(`/guilds/${cfg.guild}/members/${j.applied.id}/roles/${r}`, mt, undefined, "تراجع عن قرار"); if (!x.ok && x.status !== 404) err = why(x); }
  return { state: err ? "undo" : "undone", error: err };
}
async function run() {
  const errors = []; let n = 0;
  for (let round = 0; round < 3; round++) {
    const jobs = await sb("rpc/bot_claim", "POST", {}); if (!jobs?.length) break;
    const cfg = await config(), map = await roleMap();
    for (const j of jobs.sort((a, b) => a.id - b.id)) {
      const undoing = j.state === "undo"; let p;
      try { p = undoing ? await runUndo(j, cfg) : j.kind === "msg" ? await runMsg(j, cfg, map) : await runRoles(j, cfg, map); } catch (e) { p = { error: String(e).slice(0, 200) }; }
      n++; if (p.error && p.state !== "done") errors.push((j.data.who || "") + ": " + p.error);
      const { state, ...rest } = p;
      await sb("bot_jobs?id=eq." + j.id, "PATCH", rest);
      if (state && state !== j.state) await sb(`bot_jobs?id=eq.${j.id}&state=eq.${j.state}`, "PATCH", { state });
    }
  }
  return { n, errors };
}
// reads Discord's own audit log and stores police role changes that were not made by this bot
let ME = "";
async function watch(cfg) {
  if (!cfg.guild) return { n: 0 };
  const map = {}; for (const [n, id] of Object.entries(await roleMap())) (map[id] ||= []).push(n);
  if (!Object.keys(map).length) return { n: 0 };
  const save = (v) => sb("bot_config?on_conflict=key", "POST", [{ key: "audit", value: String(v) }], "resolution=merge-duplicates");
  if (!cfg.audit) { await save((BigInt(Date.now()) - 1420070400000n) << 22n); return { n: 0 }; }
  if (!ME) { const m = await dc("/users/@me"); if (!m.ok) return { error: why(m) }; ME = m.body.id; }
  let cur = BigInt(cfg.audit), n = 0;
  for (let i = 0; i < 5; i++) {
    const a = await dc(`/guilds/${cfg.guild}/audit-logs?action_type=25&limit=100&after=${cur}`);
    if (!a.ok) return { error: a.status === 403 ? "البوت ينقصه صلاحية View Audit Log" : why(a) };
    const es = (a.body.audit_log_entries || []).filter((e) => BigInt(e.id) > cur).sort((x, y) => BigInt(x.id) < BigInt(y.id) ? -1 : 1); if (!es.length) break;
    const nm = Object.fromEntries((a.body.users || []).map((u) => [u.id, u.username])), rows = [];
    for (const e of es) {
      if (e.user_id === ME) continue;
      const pick = (k) => (e.changes || []).filter((c) => c.key === k).flatMap((c) => c.new_value || []).filter((x) => map[x.id]).map((x) => ({ id: x.id, name: x.name, names: map[x.id] }));
      const added = pick("$add"), removed = pick("$remove"); if (!added.length && !removed.length) continue;
      rows.push({ id: e.id, at: new Date(Number((BigInt(e.id) >> 22n) + 1420070400000n)).toISOString(), actor_id: e.user_id, actor: nm[e.user_id] || e.user_id || "", target_id: e.target_id, target: nm[e.target_id] || e.target_id, added, removed, reason: e.reason ? String(e.reason).slice(0, 300) : null });
    }
    if (rows.length) await sb("role_changes?on_conflict=id", "POST", rows, "resolution=ignore-duplicates");
    n += rows.length; cur = BigInt(es.at(-1).id); await save(cur); if (es.length < 100) break;
  }
  return { n };
}
async function info(cfg) {
  if (!TOKEN()) return { error: "ما فيه توكن. أضفه في Secrets باسم DISCORD_BOT_TOKEN" };
  const me = await dc("/users/@me"); if (!me.ok) return { error: why(me) };
  const gs = await dc("/users/@me/guilds"); const o = { bot: me.body.username, guilds: (gs.body || []).map((g) => ({ id: g.id, name: g.name })), cfg };
  if (cfg.guild && o.guilds.some((g) => g.id === cfg.guild)) {
    const [c, r, m] = await Promise.all([dc(`/guilds/${cfg.guild}/channels`), dc(`/guilds/${cfg.guild}/roles`), dc(`/guilds/${cfg.guild}/members/${me.body.id}`)]);
    o.channels = (c.body || []).filter((x) => x.type === 0 || x.type === 5).map((x) => ({ id: x.id, name: x.name }));
    const roles = Array.isArray(r.body) ? r.body : [], mine = roles.filter((x) => (m.body?.roles || []).includes(x.id)), top = Math.max(0, ...mine.map((x) => x.position));
    o.canAudit = mine.some((x) => (BigInt(x.permissions) & (128n | ADMIN)) !== 0n);
    o.canRoles = mine.some((x) => (BigInt(x.permissions) & (268435456n | ADMIN)) !== 0n);
    o.roles = roles.filter((x) => x.id !== cfg.guild && !x.managed).sort((a, b) => b.position - a.position).map((x) => ({ id: x.id, name: x.name, ok: x.position < top && (BigInt(x.permissions) & ADMIN) === 0n }));
    o.map = await roleMap();
  }
  return o;
}
async function names() {
  const [ranks, mem] = await Promise.all([sb("ranks?select=name&order=sort").catch(() => []), sb("members?select=rank,sec,managers")]);
  return [...new Set(["LSPD", "Fired From Police", ...ranks.map((r) => r.name), ...mem.map((m) => m.rank), ...mem.map((m) => m.sec).filter((x) => x && x !== "-")])];
}
async function members(g) { const l = []; let after = "0"; for (let i = 0; i < 10; i++) { const r = await dc(`/guilds/${g}/members?limit=1000&after=${after}`); if (!r.ok) throw new Error(why(r)); l.push(...r.body); if (r.body.length < 1000) break; after = r.body.at(-1).user.id; } return l; }
async function match(cfg) {
  const [gm, mem, links] = await Promise.all([members(cfg.guild), sb("members?select=mid,cs,char,name"), sb("discord_links?select=mid,discord_id")]);
  const has = new Set(links.map((l) => l.mid)), used = new Set(links.map((l) => l.discord_id)), add = [], miss = [];
  for (const p of mem) {
    if (has.has(p.mid)) continue;
    let c = gm.filter((x) => !x.user.bot && p.name && x.user.username.toLowerCase() === p.name.trim().toLowerCase());
    if (c.length !== 1) c = gm.filter((x) => { if (x.user.bot) return false; const n = x.nick || x.user.global_name || "", i = n.indexOf("|"); return i > 0 && norm(n.slice(0, i)) === norm(p.cs) && norm(n.slice(i + 1)) === norm(p.char); });
    if (c.length === 1 && !used.has(c[0].user.id)) { used.add(c[0].user.id); add.push({ mid: p.mid, discord_id: c[0].user.id }); } else miss.push(p.cs + " | " + p.char);
  }
  if (add.length) await sb("discord_links", "POST", add);
  return { linked: links.length + add.length, added: add.length, miss };
}
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  try {
    const auth = req.headers.get("Authorization") || "", u = await fetch(URL_ + "/auth/v1/user", { headers: { apikey: KEY, Authorization: auth } });
    if (!u.ok) return out({ error: "denied" }, 401);
    const uid = (await u.json()).id, role = (await sb("accounts?select=role&user_id=eq." + uid))[0]?.role;
    if (!["owner", "admin", "super", "staff"].includes(role)) return out({ error: "denied" }, 403);
    const b = await req.json().catch(() => ({}));
    if (b.action === "run") return out(await run());
    if (b.action === "watch") return out(await watch(await config()));
    if (role !== "owner") return out({ error: "denied" }, 403);
    let cfg = await config();
    if (b.action === "save") {
      const ok = (x) => /^[0-9]{15,22}$/.test(x || "");
      const rows = []; if (ok(b.guild)) { rows.push({ key: "guild", value: b.guild }); if (b.guild !== cfg.guild) { await sb("role_map?name=neq.", "DELETE"); await sb("bot_config?key=in.(warn,decision,roles,audit)", "DELETE"); b.roles = false; } }
      for (const k of ["warn", "decision"]) if (ok(b[k])) rows.push({ key: k, value: b[k] });
      if (typeof b.roles === "boolean") rows.push({ key: "roles", value: b.roles ? "1" : "0" });
      if (rows.length) await sb("bot_config?on_conflict=key", "POST", rows, "resolution=merge-duplicates");
      cfg = await config();
    }
    if (b.action === "off") { await sb("bot_config?key=neq.", "DELETE"); return out({ ok: true }); }
    if (b.action === "map") { if (b.role_id) await sb("role_map?on_conflict=name", "POST", [{ name: String(b.name).slice(0, 80), role_id: b.role_id }], "resolution=merge-duplicates"); else await sb("role_map?name=eq." + encodeURIComponent(b.name), "DELETE"); }
    if (b.action === "auto") {
      const i = await info(cfg); if (!i.roles) return out({ error: i.error || "اختر السيرفر أول" });
      const all = [...new Set([...(await names()), ...(b.names || []).map((x) => String(x).slice(0, 80))])], rows = [];
      for (const n of all) if (!i.map[n]) { const want = [n, ALIAS[n]].filter(Boolean).map(norm); const c = i.roles.filter((r) => r.ok && want.includes(norm(r.name))); if (c.length === 1) rows.push({ name: n, role_id: c[0].id }); }
      if (rows.length) await sb("role_map?on_conflict=name", "POST", rows, "resolution=merge-duplicates");
    }
    if (b.action === "match") { if (!cfg.guild) return out({ error: "اختر السيرفر أول" }); return out(await match(cfg)); }
    if (b.action === "test") { const r = []; for (const k of ["warn", "decision"]) if (cfg[k]) { const x = await dc(`/channels/${cfg[k]}/messages`, "POST", { content: `> **Officer :** U-00 | Test\n> **${k === "warn" ? "Warning" : "Rank"} :** رسالة تجربة\n> **Reason :** التأكد من الربط\n> **Issued By :** Internal Affairs (I.A)`, allowed_mentions: { parse: [] } }); if (!x.ok) r.push(k + ": " + why(x)); } return out(r.length ? { error: r.join(" · ") } : { ok: true }); }
    return out(await info(cfg));
  } catch (e) { return out({ error: String(e.message || e).slice(0, 300) }, 200); }
});
