import type { TonalMovement } from '@dlwiest/ts-tonal-client';
import { getCachedMovements, loadMovements } from '../tonal/client.js';

interface SearchInput {
  muscleGroups?: string[];
  armPosition?: string[];
  bodyRegion?: string[];
  onMachine?: boolean;
  pushPull?: string[];
  nameQuery?: string;
  limit?: number;
}

export async function searchMovements(input: SearchInput): Promise<string> {
  let movements = getCachedMovements();

  // If cache is empty (e.g. API returned nothing at startup), try once more.
  if (movements.length === 0) {
    movements = await loadMovements();
  }

  if (movements.length === 0) {
    return 'Movement library is empty — Tonal API may be temporarily unavailable. Try again in a moment.';
  }

  const limit = input.limit ?? 25;

  let results = movements.filter((m) => {
    // Only exclude movements explicitly marked inactive; treat undefined as active.
    if (m.active === false) return false;

    if (input.muscleGroups?.length) {
      const has = input.muscleGroups.some((g) =>
        m.muscleGroups.some((mg) => mg.toLowerCase() === g.toLowerCase()),
      );
      if (!has) return false;
    }

    if (input.armPosition?.length) {
      const family = (m.family ?? '').toLowerCase();
      const familyDisplay = (m.familyDisplay ?? '').toLowerCase();
      const has = input.armPosition.some(
        (ap) =>
          family.includes(ap.toLowerCase()) ||
          familyDisplay.includes(ap.toLowerCase()),
      );
      if (!has) return false;
    }

    if (input.bodyRegion?.length) {
      const region = (m.bodyRegion ?? '').toLowerCase();
      const has = input.bodyRegion.some((r) =>
        region.includes(r.toLowerCase()),
      );
      if (!has) return false;
    }

    if (input.onMachine !== undefined) {
      if (input.onMachine && !m.onMachine) return false;
      if (!input.onMachine && m.onMachine) return false;
    }

    if (input.pushPull?.length) {
      const pp = (m.pushPull ?? '').toLowerCase();
      const has = input.pushPull.some((p) => pp.includes(p.toLowerCase()));
      if (!has) return false;
    }

    if (input.nameQuery) {
      const q = input.nameQuery.toLowerCase();
      if (!m.name.toLowerCase().includes(q) && !m.shortName?.toLowerCase().includes(q)) {
        return false;
      }
    }

    return true;
  });

  results = results.slice(0, limit);

  if (results.length === 0) {
    return 'No movements found matching those filters. Try broadening the search (fewer filters or different muscle groups).';
  }

  const lines = results.map((m) => formatMovement(m));
  return `Found ${results.length} movement${results.length === 1 ? '' : 's'}:\n\n${lines.join('\n')}`;
}

function formatMovement(m: TonalMovement): string {
  const muscles = m.muscleGroups.join(', ');
  const location = m.onMachine ? 'on-machine' : 'off-machine';
  const type = m.countReps ? 'reps' : 'duration';
  const family = m.familyDisplay ?? m.family ?? '';
  return `• ${m.name}  [${muscles}]  ${family}  ${location}  ${type}`;
}
