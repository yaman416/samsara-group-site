"use client";
import { useEffect, useState, type CSSProperties, type ReactNode } from "react";
import { useParams } from "next/navigation";
import Link from "next/link";
import Image from "next/image";
import SiteLayout from "@/components/SiteLayout";
import { formatPlayerName } from "@/lib/playerName";

type ClubRef = { id: string; name: string; short_code: string; home_color: string; away_color: string; logo_url: string | null };
type GoalScorer = { id: string; minute: number | null; is_own_goal: boolean; is_penalty: boolean; club_id: string; players: { full_name: string; jersey_number: number } | null; clubs: { name: string; short_code: string } | null };
type Card = { id: string; player_name: string; card_type: string; minute: number | null; club_id: string | null };
type Fixture = {
  id: string; week: number; venue: string | null; played_at: string | null; status: string;
  home_club: ClubRef; away_club: ClubRef;
  results: { home_score: number; away_score: number }[] | { home_score: number; away_score: number } | null;
  goal_scorers: GoalScorer[];
  cards: Card[];
};

type Side = "home" | "away" | null;
type CardKind = "yellow" | "red" | "yellow_red";
type MatchEvent = { key: string; minute: number | null; side: Side; kind: "goal" | "card"; name: string; note: "" | "OG" | "P"; card?: CardKind };

function initials(name: string) {
  return name.replace(/ (FC|Football Club)$/i, "").split(" ").map((w: string) => w[0]).join("").slice(0, 3).toUpperCase();
}

function ClubBadge({ club, size = 64 }: { club: ClubRef; size?: number }) {
  if (club.logo_url) return <Image src={club.logo_url} alt="" width={size} height={size} style={{ width: size, height: size, objectFit: "contain", flexShrink: 0 }} />;
  return (
    <span style={{ width: size, height: size, flexShrink: 0, display: "inline-flex", alignItems: "center", justifyContent: "center", borderRadius: size * 0.2, background: club.home_color || "#101820", color: "#fff", fontSize: size * 0.3, fontWeight: 700 }}>
      {initials(club.name)}
    </span>
  );
}

function BallIcon({ size = 14, color = "currentColor" }: { size?: number; color?: string }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" aria-hidden="true" style={{ flexShrink: 0, display: "block" }}>
      <circle cx="12" cy="12" r="10" stroke={color} strokeWidth="1.8" />
      <path d="M12 7.2l3.9 2.8-1.5 4.6H9.6L8.1 10z" fill={color} />
      <path d="M12 7.2V2.4M15.9 10l4.6-1.5M14.4 14.6l2.8 3.9M9.6 14.6l-2.8 3.9M8.1 10L3.5 8.5" stroke={color} strokeWidth="1.5" />
    </svg>
  );
}

function CardIcon({ type, size = 12 }: { type?: CardKind; size?: number }) {
  const w = Math.round(size * 0.75);
  const chip = (bg: string, extra?: CSSProperties) => <span style={{ display: "block", width: w, height: size, borderRadius: 2, background: bg, ...extra }} />;
  const label = type === "red" ? "Red card" : type === "yellow_red" ? "Second yellow, red card" : "Yellow card";
  return (
    <span role="img" aria-label={label} style={{ position: "relative", display: "inline-block", width: type === "yellow_red" ? w + 4 : w, height: size, flexShrink: 0 }}>
      {type === "yellow_red"
        ? <>{chip("#f0b429", { position: "absolute", left: 0, top: 0 })}{chip("#cf2e24", { position: "absolute", left: 4, top: 0, boxShadow: "-1px 0 0 #fff" })}</>
        : chip(type === "red" ? "#cf2e24" : "#f0b429")}
    </span>
  );
}

function cardKind(t: string): CardKind {
  if (t === "red") return "red";
  if (t === "yellow_red" || t === "second_yellow") return "yellow_red";
  return "yellow";
}

// Header scorer lines, FotMob style: one line per player, all their minutes on it ("Silva 27', 60'").
type ScorerLine = { key: string; name: string; minutes: number[]; count: number; note: string };
function scorerLines(events: MatchEvent[], side: "home" | "away"): ScorerLine[] {
  const lines = new Map<string, ScorerLine>();
  for (const e of events) {
    if (e.kind !== "goal" || e.side !== side) continue;
    const key = `${e.name}:${e.note}`;
    const line = lines.get(key) ?? { key, name: e.name, minutes: [], count: 0, note: e.note };
    line.count += 1;
    if (e.minute != null) line.minutes.push(e.minute);
    lines.set(key, line);
  }
  return [...lines.values()];
}

function lineText(l: ScorerLine) {
  const mins = l.minutes.map(m => `${m}'`).join(", ");
  const extra = l.count > 1 && l.minutes.length < l.count ? ` ×${l.count}` : "";
  return `${l.name}${mins ? ` ${mins}` : ""}${extra}${l.note ? ` (${l.note})` : ""}`;
}

const F = "'DM Sans',system-ui,sans-serif";
const LORA = "Lora,Georgia,serif";

export default function MatchPage() {
  const { id } = useParams<{ id: string }>();
  const [fixture, setFixture] = useState<Fixture | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");

  useEffect(() => {
    if (!id) return;
    fetch(`/api/public/fixture?id=${id}`)
      .then(r => r.ok ? r.json() : Promise.reject("Not found"))
      .then(setFixture)
      .catch(() => setError("Match not found."))
      .finally(() => setLoading(false));
  }, [id]);

  if (loading) return (
    <SiteLayout activeNav="season">
      <div style={{ minHeight: "60vh", display: "flex", alignItems: "center", justifyContent: "center", background: "#f4f4f1" }}>
        <div style={{ fontSize: 15, color: "#66707d", fontFamily: F }}>Loading...</div>
      </div>
    </SiteLayout>
  );

  if (error || !fixture) return (
    <SiteLayout activeNav="season">
      <div style={{ minHeight: "60vh", display: "flex", alignItems: "center", justifyContent: "center", background: "#f4f4f1" }}>
        <div style={{ textAlign: "center" }}>
          <h1 style={{ fontSize: 15, fontWeight: 400, color: "#66707d", fontFamily: F, margin: "0 0 16px" }}>Match not found.</h1>
          <Link href="/season" style={{ fontFamily: F, fontSize: 14, color: "#101820" }}>Back to Season 3</Link>
        </div>
      </div>
    </SiteLayout>
  );

  const r = Array.isArray(fixture.results) ? (fixture.results[0] ?? null) : (fixture.results ?? null);
  const done = fixture.status === "completed";
  const d = fixture.played_at ? new Date(fixture.played_at) : null;
  const dateStr = d ? d.toLocaleDateString("en-AU", { weekday: "long", day: "numeric", month: "long", year: "numeric", timeZone: "Australia/Sydney" }) : "Date TBC";
  const timeStr = d ? d.toLocaleTimeString("en-AU", { hour: "numeric", minute: "2-digit", timeZone: "Australia/Sydney" }) : "";

  const homeId = fixture.home_club.id;
  const awayId = fixture.away_club.id;
  const sideOf = (clubId: string | null): Side => clubId === homeId ? "home" : clubId === awayId ? "away" : null;
  const flip = (s: Side): Side => s === "home" ? "away" : s === "away" ? "home" : null;

  // Every goal and card, each on the side of the team it counts for.
  // An own goal is listed under the team it was scored for, as on the scoreboard.
  const events: MatchEvent[] = [];
  for (const g of fixture.goal_scorers ?? []) {
    const own = sideOf(g.club_id);
    events.push({
      key: `g:${g.id}`, minute: g.minute, kind: "goal",
      side: g.is_own_goal ? flip(own) : own,
      name: formatPlayerName(g.players?.full_name) || "Unknown",
      note: g.is_own_goal ? "OG" : g.is_penalty ? "P" : "",
    });
  }
  for (const c of fixture.cards ?? []) {
    events.push({
      key: `c:${c.id}`, minute: c.minute, kind: "card", side: sideOf(c.club_id),
      name: formatPlayerName(c.player_name.replace(/\s*\((c|vc)\)\s*$/i, "")),
      note: "", card: cardKind(c.card_type),
    });
  }
  // By minute; events with no minute recorded go last, goals before cards.
  events.sort((a, b) => (a.minute ?? 999) - (b.minute ?? 999) || (a.kind === b.kind ? 0 : a.kind === "goal" ? -1 : 1));

  const homeLines = scorerLines(events, "home");
  const awayLines = scorerLines(events, "away");
  const reds = events.filter(e => e.kind === "card" && e.card !== "yellow" && e.side);
  const missingMinutes = events.some(e => e.minute == null);

  const homeWon = r && r.home_score > r.away_score;
  const awayWon = r && r.away_score > r.home_score;

  const teamCol = (club: ClubRef, won: boolean | null) => (
    <div style={{ display: "flex", flexDirection: "column", alignItems: "center", gap: 12, textAlign: "center", minWidth: 0 }}>
      <ClubBadge club={club} size={72} />
      <div style={{ fontFamily: LORA, fontSize: "clamp(15px,3vw,24px)", fontWeight: 600, lineHeight: 1.2, textWrap: "balance", overflowWrap: "anywhere" }}>{club.name}</div>
      {won && <div style={{ fontSize: 10, fontWeight: 600, letterSpacing: ".14em", textTransform: "uppercase", color: "#f5a623", marginTop: -4 }}>Winner</div>}
    </div>
  );

  // Header lines under the score: home names right-aligned, away names left-aligned, icon in the middle.
  const headerRow = (icon: ReactNode, label: string, home: string[], away: string[]) => (
    <div style={{ display: "grid", gridTemplateColumns: "1fr 28px 1fr", alignItems: "start", columnGap: 10 }}>
      <ul aria-label={`${fixture.home_club.name} ${label}`} style={{ listStyle: "none", margin: 0, padding: 0, textAlign: "right", display: "grid", gap: 4 }}>
        {home.map((t, i) => <li key={i}>{t}</li>)}
      </ul>
      <div style={{ display: "flex", justifyContent: "center", paddingTop: 3, color: "#98a1ab" }}>{icon}</div>
      <ul aria-label={`${fixture.away_club.name} ${label}`} style={{ listStyle: "none", margin: 0, padding: 0, textAlign: "left", display: "grid", gap: 4 }}>
        {away.map((t, i) => <li key={i}>{t}</li>)}
      </ul>
    </div>
  );

  // Icon always sits next to the minute: home rows read "Name [icon] | 35'", away rows "35' | [icon] Name".
  const eventLabel = (e: MatchEvent, align: "left" | "right") => {
    const icon = (
      <span style={{ width: 16, display: "flex", justifyContent: "center", flexShrink: 0, color: "#101820" }}>
        {e.kind === "goal" ? <BallIcon size={15} /> : <CardIcon type={e.card} size={14} />}
      </span>
    );
    const text = (
      <span style={{ minWidth: 0, textAlign: align, overflowWrap: "anywhere" }}>
        <span style={{ fontWeight: 500, color: "#101820" }}>{e.name}</span>
        {e.note && <span style={{ color: "#66707d" }}> ({e.note === "OG" ? "own goal" : "pen"})</span>}
      </span>
    );
    return (
      <div style={{ display: "flex", alignItems: "center", gap: 8, justifyContent: align === "right" ? "flex-end" : "flex-start", minWidth: 0 }}>
        {align === "right" ? <>{text}{icon}</> : <>{icon}{text}</>}
      </div>
    );
  };

  return (
    <SiteLayout activeNav="season">
      {/* Hero */}
      <section style={{ background: "#101820", color: "#fff", padding: "48px 0 0" }}>
        <div style={{ maxWidth: 900, margin: "0 auto", padding: "0 20px" }}>
          {/* Breadcrumb */}
          <div style={{ display: "flex", alignItems: "center", gap: 10, fontSize: 11, fontWeight: 500, letterSpacing: ".14em", textTransform: "uppercase", color: "#98a1ab", marginBottom: 36 }}>
            <Link href="/season" style={{ color: "#98a1ab", display: "inline-block", padding: "6px 0" }}>Season 3</Link>
            <span>/</span>
            <span>Week {fixture.week}</span>
          </div>

          <h1 style={{ position: "absolute", width: 1, height: 1, overflow: "hidden", clip: "rect(0 0 0 0)", whiteSpace: "nowrap" }}>
            {fixture.home_club.name} vs {fixture.away_club.name}, Week {fixture.week}
          </h1>

          {/* Score block */}
          <div style={{ display: "grid", gridTemplateColumns: "minmax(0,1fr) auto minmax(0,1fr)", alignItems: "start", gap: "clamp(8px,3vw,24px)" }}>
            {teamCol(fixture.home_club, !!homeWon)}
            <div style={{ textAlign: "center", paddingTop: 8 }}>
              {done && r ? (
                <div style={{ fontFamily: LORA, fontSize: "clamp(44px,9vw,80px)", fontWeight: 600, letterSpacing: "-.02em", lineHeight: 1, whiteSpace: "nowrap" }}>
                  {r.home_score}<span style={{ color: "#66707d", fontSize: "0.6em", margin: "0 .25em", verticalAlign: ".12em" }}>-</span>{r.away_score}
                </div>
              ) : (
                <div style={{ fontFamily: LORA, fontSize: 36, fontWeight: 500, color: "#66707d" }}>vs</div>
              )}
              <div style={{ marginTop: 12, fontSize: 13, fontWeight: 500, color: "#98a1ab" }}>
                {done ? "Full time" : "Scheduled"}
              </div>
            </div>
            {teamCol(fixture.away_club, !!awayWon)}
          </div>

          {/* Scorers under the score, each under their own team */}
          {done && (homeLines.length > 0 || awayLines.length > 0 || reds.length > 0) && (
            <div style={{ marginTop: 26, display: "grid", gap: 10, fontSize: 14, lineHeight: 1.4, color: "#c9cfd6" }}>
              {(homeLines.length > 0 || awayLines.length > 0) &&
                headerRow(<BallIcon size={15} />, "goals", homeLines.map(lineText), awayLines.map(lineText))}
              {reds.length > 0 &&
                headerRow(<CardIcon type="red" size={13} />, "red cards",
                  reds.filter(e => e.side === "home").map(e => `${e.name}${e.minute != null ? ` ${e.minute}'` : ""}`),
                  reds.filter(e => e.side === "away").map(e => `${e.name}${e.minute != null ? ` ${e.minute}'` : ""}`))}
            </div>
          )}

          {/* Meta row */}
          <div style={{ marginTop: 36, borderTop: "1px solid rgba(255,255,255,.10)", padding: "20px 0", display: "flex", columnGap: 28, rowGap: 6, flexWrap: "wrap", fontSize: 13, color: "#98a1ab" }}>
            <span>Week {fixture.week}</span>
            {d && <span>{dateStr} · {timeStr}</span>}
            {fixture.venue && <span>{fixture.venue}</span>}
          </div>
        </div>
      </section>

      {/* Match details */}
      <section style={{ background: "#f4f4f1", padding: "40px 0 96px" }}>
        <div style={{ maxWidth: 900, margin: "0 auto", padding: "0 20px", display: "grid", gap: 20 }}>

          {/* Timeline: home team's goals and cards on the left, away team's on the right, minute in the middle */}
          {done && events.length > 0 && (
            <div style={{ background: "#fff", border: "1px solid rgba(17,24,39,.10)", borderRadius: 18, padding: "clamp(18px,4vw,28px)" }}>
              <div style={{ fontSize: 11, fontWeight: 600, letterSpacing: ".12em", textTransform: "uppercase", color: "#66707d", marginBottom: 18 }}>Match events</div>

              {/* Team heading row */}
              <div style={{ display: "grid", gridTemplateColumns: "minmax(0,1fr) 46px minmax(0,1fr)", alignItems: "center", gap: 8, paddingBottom: 14, marginBottom: 6, borderBottom: "1px solid rgba(17,24,39,.08)" }}>
                <div style={{ display: "flex", alignItems: "center", justifyContent: "flex-end", gap: 8, minWidth: 0 }}>
                  <span style={{ fontSize: 13, fontWeight: 600, color: "#101820", textAlign: "right", overflowWrap: "anywhere" }}>{fixture.home_club.name}</span>
                  <ClubBadge club={fixture.home_club} size={24} />
                </div>
                <div />
                <div style={{ display: "flex", alignItems: "center", gap: 8, minWidth: 0 }}>
                  <ClubBadge club={fixture.away_club} size={24} />
                  <span style={{ fontSize: 13, fontWeight: 600, color: "#101820", overflowWrap: "anywhere" }}>{fixture.away_club.name}</span>
                </div>
              </div>

              <ol style={{ listStyle: "none", margin: 0, padding: 0 }}>
                {events.map(e => (
                  <li key={e.key} style={{ display: "grid", gridTemplateColumns: "minmax(0,1fr) 46px minmax(0,1fr)", alignItems: "center", gap: 8, padding: "10px 0", borderBottom: "1px solid rgba(17,24,39,.05)", fontSize: 14, lineHeight: 1.35 }}>
                    <div>{e.side === "home" ? eventLabel(e, "right") : e.side === null ? <span style={{ color: "#66707d", fontSize: 13 }}>Team not recorded</span> : null}</div>
                    <div style={{ display: "flex", justifyContent: "center" }}>
                      <span style={{ minWidth: 38, textAlign: "center", fontSize: 12, fontWeight: 600, padding: "3px 6px", borderRadius: 999, background: "#f1f2f0", color: e.minute != null ? "#101820" : "#98a1ab", fontVariantNumeric: "tabular-nums" }}>
                        {e.minute != null ? `${e.minute}'` : "–"}
                      </span>
                    </div>
                    <div>{e.side === "away" || e.side === null ? eventLabel(e, "left") : null}</div>
                  </li>
                ))}
              </ol>

              {missingMinutes && (
                <p style={{ margin: "14px 0 0", fontSize: 12, color: "#8a929c" }}>
                  &ndash; means the minute was not recorded for that event.
                </p>
              )}
            </div>
          )}

          {/* Club links */}
          <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit,minmax(min(100%,240px),1fr))", gap: 16 }}>
            {[fixture.home_club, fixture.away_club].map(club => (
              <Link key={club.id} href={`/clubs/${club.short_code.toLowerCase()}`}
                style={{ background: "#fff", border: "1px solid rgba(17,24,39,.10)", borderRadius: 14, padding: "20px 22px", display: "flex", alignItems: "center", gap: 14, color: "#101820", textDecoration: "none" }}>
                <ClubBadge club={club} size={40} />
                <div>
                  <div style={{ fontWeight: 600, fontSize: 15 }}>{club.name}</div>
                  <div style={{ fontSize: 12, color: "#66707d", marginTop: 3 }}>View club profile</div>
                </div>
              </Link>
            ))}
          </div>

          {/* Back */}
          <Link href="/season" style={{ fontFamily: F, fontSize: 14, color: "#66707d", textDecoration: "none", display: "inline-flex", alignItems: "center", gap: 6, padding: "8px 0" }}>
            Back to Season 3
          </Link>
        </div>
      </section>
    </SiteLayout>
  );
}
