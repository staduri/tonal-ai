import type { TonalMuscleReadiness } from '@dlwiest/ts-tonal-client';
import { getClient } from '../tonal/client.js';

const EXCELLENT = 80;
const GOOD = 60;

export async function getMuscleReadiness(): Promise<string> {
  const readiness: TonalMuscleReadiness = await getClient().getMuscleReadiness();

  const entries = Object.entries(readiness) as Array<[string, number]>;
  if (entries.length === 0) return 'No muscle readiness data available yet.';

  const sorted = [...entries].sort(([, a], [, b]) => b - a);

  const lines = sorted.map(([muscle, pct]) => {
    const bar = buildBar(pct);
    const label =
      pct >= EXCELLENT ? '✓ Ready' : pct >= GOOD ? '~ Recovering' : '✗ Rest';
    return `  ${muscle.padEnd(14)} ${bar} ${String(pct).padStart(3)}%  ${label}`;
  });

  return `Muscle Readiness:\n${lines.join('\n')}`;
}

function buildBar(pct: number): string {
  const filled = Math.round(pct / 10);
  return '█'.repeat(filled) + '░'.repeat(10 - filled);
}
