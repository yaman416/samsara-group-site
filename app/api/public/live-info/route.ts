import { NextRequest, NextResponse } from "next/server";
import { supabaseAdmin } from "@/lib/supabase-admin";

// Extra data for the scoreboard's pop-up panel (public/broadcast/scoreboard.html):
// the league table, the top scorers and the day's finished matches. Same public data
// as the website's table, scorers and results pages: club names, crests, scores, scorer names.
// GET /api/public/live-info               -> the season and day of the match set "on air"
// GET /api/public/live-info?fixture=ID    -> the season and day of that match

export const dynamic = "force-dynamic";

type Club = { id: string; name: string; short_code: string; logo_url: string | null };
const one = <T,>(x: T | T[] | null): T | null => (Array.isArray(x) ? x[0] ?? null : x);

export async function GET(req: NextRequest) {
  let fixtureId = req.nextUrl.searchParams.get("fixture");
  if (!fixtureId) {
    const { data: st } = await supabaseAdmin.from("broadcast_state").select("fixture_id").eq("id", 1).maybeSingle();
    fixtureId = st?.fixture_id ?? null;
  }

  // Season and match day: from the on-air match, otherwise the active season and today.
  let seasonId: string | null = null, dayAt = Date.now(), live: string[] = [];
  if (fixtureId && /^[0-9a-f-]{36}$/i.test(fixtureId)) {
    const { data: f } = await supabaseAdmin.from("fixtures").select("id, season_id, played_at, home_club_id, away_club_id").eq("id", fixtureId).maybeSingle();
    if (f) {
      seasonId = f.season_id;
      if (f.played_at) dayAt = Date.parse(f.played_at);
      live = [f.home_club_id, f.away_club_id];
    }
  }
  if (!seasonId) {
    const { data: s } = await supabaseAdmin.from("seasons").select("id").eq("is_active", true).limit(1).maybeSingle();
    seasonId = s?.id ?? null;
  }
  if (!seasonId) return NextResponse.json({ table: [], scorers: [], earlier: [] });

  const [fx, cl, gs] = await Promise.all([
    supabaseAdmin.from("fixtures").select("id, played_at, home_club_id, away_club_id, results(home_score, away_score)")
      .eq("season_id", seasonId).eq("status", "completed"),
    supabaseAdmin.from("clubs").select("id, name, short_code, logo_url"),
    supabaseAdmin.from("goal_scorers").select("player_id, players(full_name), clubs(id), fixtures!inner(season_id, status)")
      .eq("is_own_goal", false).eq("fixtures.season_id", seasonId).eq("fixtures.status", "completed"),
  ]);
  if (fx.error || cl.error || gs.error) return NextResponse.json({ error: "Live info unavailable" }, { status: 500 });

  const clubs = new Map((cl.data as Club[]).map(c => [c.id, c]));
  const short = (id: string) => ({ short: clubs.get(id)?.short_code ?? "", name: clubs.get(id)?.name ?? "", logo: clubs.get(id)?.logo_url ?? null });

  // League table (same rules as /api/public/league-table).
  const t = new Map<string, { club_id: string; p: number; gf: number; ga: number; pts: number }>();
  const row = (id: string) => { if (!t.has(id)) t.set(id, { club_id: id, p: 0, gf: 0, ga: 0, pts: 0 }); return t.get(id)!; };
  const H12 = 12 * 3600 * 1000, earlier: unknown[] = [];
  for (const f of fx.data ?? []) {
    const r = one(f.results as { home_score: number; away_score: number } | { home_score: number; away_score: number }[] | null);
    if (!r) continue;
    const h = row(f.home_club_id), a = row(f.away_club_id);
    h.p++; a.p++; h.gf += r.home_score; h.ga += r.away_score; a.gf += r.away_score; a.ga += r.home_score;
    if (r.home_score > r.away_score) h.pts += 3; else if (r.home_score < r.away_score) a.pts += 3; else { h.pts++; a.pts++; }
    // Earlier today: finished matches on the same match day (any ground), not the one on air.
    if (f.id !== fixtureId && f.played_at && Math.abs(Date.parse(f.played_at) - dayAt) < H12)
      earlier.push({ played_at: f.played_at, home: short(f.home_club_id), away: short(f.away_club_id), home_score: r.home_score, away_score: r.away_score });
  }
  const table = [...t.values()]
    .map(r => ({ ...short(r.club_id), played: r.p, gd: r.gf - r.ga, gf: r.gf, points: r.pts, live: live.includes(r.club_id) }))
    .sort((a, b) => b.points - a.points || b.gd - a.gd || b.gf - a.gf || a.name.localeCompare(b.name))
    .map((r, i) => ({ position: i + 1, ...r }));
  (earlier as { played_at: string }[]).sort((a, b) => a.played_at.localeCompare(b.played_at));

  // Top scorers this season.
  const m = new Map<string, { name: string; club: string; goals: number }>();
  for (const g of gs.data ?? []) {
    const id = g.player_id ?? "?";
    const p = one(g.players as { full_name: string } | { full_name: string }[] | null);
    const c = one(g.clubs as { id: string } | { id: string }[] | null);
    if (!m.has(id)) m.set(id, { name: p?.full_name ?? "Unknown", club: c?.id ?? "", goals: 0 });
    m.get(id)!.goals++;
  }
  const scorers = [...m.values()].sort((a, b) => b.goals - a.goals || a.name.localeCompare(b.name)).slice(0, 5)
    .map(s => ({ ...short(s.club), name: s.name, goals: s.goals }));

  return NextResponse.json({ table, scorers, earlier },
    { headers: { "Cache-Control": "public, max-age=0, s-maxage=20, stale-while-revalidate=20" } });
}
