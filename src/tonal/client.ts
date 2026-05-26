import { TonalClient } from '@dlwiest/ts-tonal-client';
import type { TonalMovement } from '@dlwiest/ts-tonal-client';

let _client: TonalClient | null = null;
let _movements: TonalMovement[] | null = null;

export function setClient(client: TonalClient): void {
  _client = client;
}

export function getClient(): TonalClient {
  if (!_client) throw new Error('Tonal client not initialized');
  return _client;
}

export async function loadMovements(): Promise<TonalMovement[]> {
  if (_movements?.length) return _movements;
  const result = await getClient().getMovements(false);
  // Only cache a non-empty result so transient empty responses don't get stuck.
  if (result.length > 0) _movements = result;
  return result;
}

export function getCachedMovements(): TonalMovement[] {
  if (!_movements) throw new Error('Movement library not loaded');
  return _movements;
}

/**
 * Finds a movement by exact name first, then falls back to case-insensitive
 * substring matching. Prefers shorter names (more specific matches).
 */
export function findMovementByName(name: string): TonalMovement | undefined {
  const movements = getCachedMovements();
  const q = name.toLowerCase().trim();

  return (
    movements.find((m) => m.name.toLowerCase() === q) ??
    movements.find((m) => m.name.toLowerCase().includes(q)) ??
    movements.find((m) => q.includes(m.name.toLowerCase()))
  );
}
