# Design and video skills for Samsara Group work

Added 11 Dec 2026 at Yaman's request. Unmodified copies of the upstream skills (test files removed).

| Skill | Upstream | Commit | Licence | Use for |
|---|---|---|---|---|
| hyperframes, hyperframes-cli | github.com/heygen-com/hyperframes | e2239ca | Apache 2.0 | HTML posters to MP4: animated posters, score reveals, reel intros/outros |
| impeccable | github.com/pbakaus/impeccable | fa4e80b | Apache 2.0 | Check posters and site pages for "AI-looking" layout, contrast, spacing |
| taste-skill | github.com/Leonxlnx/taste-skill | 952435f | MIT | Website pages on samsara-group-site only |

## Samsara rules that override the skills

- Telemetry off. Run with `DO_NOT_TRACK=1`, then `hyperframes telemetry disable` and `impeccable telemetry off`. Answer "no" to the HyperFrames usage note.
- Fonts: Inter only (see project memory, font standard). Ignore Impeccable's `overused-font` warning about Inter.
- Keep the approved Samsara look and sponsor strip. Show Yaman a concept board before any new look.
- Do not let Impeccable install hooks or skills globally; do not run `hyperframes init` without `--skip-skills`.
- Music: licensed tracks only (Pixabay or tracks Yaman supplies), about -14 LUFS.

## Running in a cloud session

```bash
export DO_NOT_TRACK=1
HF=/home/user/samsara-group-site/.claude/skills/hyperframes/scripts/plugin-cli.mjs
node $HF init my-video --example=blank --resolution=portrait --non-interactive --skip-skills
cd my-video && node $HF render -o out.mp4 -q delivery
IMP=/home/user/samsara-group-site/.claude/skills/impeccable/scripts/impeccable
$IMP detect path/to/poster.html
```

Tested 11 Dec 2026: a 3 s 1080x1920 Inter title rendered in 8 s; Impeccable detect ran on the Week 2 game day poster.
