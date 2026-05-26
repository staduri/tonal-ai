# tonal-ai

AI-native chat interface for creating Tonal workouts. Describe what you want — available time, muscle focus, intensity, arm restrictions — and Claude designs and pushes the workout directly to your Tonal device.

## How it works

1. You authenticate with your Tonal account at session start (credentials are not stored)
2. Claude checks your muscle readiness and recent workout history
3. You describe the workout you want in plain language
4. Claude searches Tonal's exercise library, designs the workout, and shows you a preview
5. You confirm, and the workout appears on your Tonal

## Setup

```bash
npm install

cp .env.example .env
# Add your ANTHROPIC_API_KEY to .env
```

## Run

```bash
npm run dev
```

You'll be prompted for your Tonal email and password. These are used only for the current session and are never stored.

## Example conversation

```
You: I have 35 minutes. Upper body push, moderate intensity. My left shoulder is a bit sore so avoid overhead pressing.

Claude: Checking your muscle readiness and recent workouts...
Your chest and triceps are fully recovered. Found a shoulder flare-up note — I'll keep everything incline and flat.

Here's what I'm thinking:

  CHEST & TRICEPS — MODERATE (35 min)
  ─────────────────────────────────────
  1. Incline Press          3 × 10
  2. Flat Chest Fly         3 × 12
  3. Cable Crossover        3 × 12
  4. Tricep Pushdown        3 × 12
  5. Overhead Tricep Ext    3 × 10  ← estimated ~32 min

  Looks like ~32 minutes. Want to add one more set or swap anything?

You: Looks great, add it.

Claude: Done — "Chest & Triceps (35 min)" is now on your Tonal.
```

## Environment variables

| Variable | Required | Description |
|---|---|---|
| `ANTHROPIC_API_KEY` | Yes | Your Anthropic API key |
| `TONAL_USERNAME` | No | Skip the credential prompt (dev convenience) |
| `TONAL_PASSWORD` | No | Skip the credential prompt (dev convenience) |

## Tech

- [Claude API](https://docs.anthropic.com) — `claude-sonnet-4-6` with tool use
- [`@dlwiest/ts-tonal-client`](https://github.com/dlwiest/ts-tonal-client) — Tonal API client
- TypeScript, Node.js
