import type { TonalWorkoutEstimateSet } from '@dlwiest/ts-tonal-client';
import { findMovementByName } from './client.js';

export interface ExerciseInput {
  movementName: string;
  sets: number;
  reps?: number;
  duration?: number;
  weight?: number;
  isWarmup?: boolean;
  /** Exercises sharing a block number will be interleaved as a superset. */
  block?: number;
}

export type { TonalWorkoutEstimateSet as WorkoutSet };

export function exercisesToSets(exercises: ExerciseInput[]): TonalWorkoutEstimateSet[] {
  const sets: TonalWorkoutEstimateSet[] = [];

  // Group exercises by block — exercises without a block get their own block.
  const blockMap = new Map<number, ExerciseInput[]>();
  exercises.forEach((ex, i) => {
    const blockKey = ex.block ?? -(i + 1); // negative keys = solo blocks
    if (!blockMap.has(blockKey)) blockMap.set(blockKey, []);
    blockMap.get(blockKey)!.push(ex);
  });

  let blockNumber = 0;
  for (const blockExercises of blockMap.values()) {
    const maxSets = Math.max(...blockExercises.map((e) => e.sets));

    for (let round = 1; round <= maxSets; round++) {
      blockExercises.forEach((ex, exIdx) => {
        if (round > ex.sets) return; // this exercise has fewer sets

        const movement = findMovementByName(ex.movementName);
        if (!movement) {
          throw new Error(
            `Movement not found: "${ex.movementName}". Use exact names from search_movements results.`,
          );
        }

        const set: TonalWorkoutEstimateSet = {
          movementId: movement.id,
          blockNumber,
          setGroup: exIdx,
          blockStart: exIdx === 0,
          repetition: round,
          repetitionTotal: ex.sets,
          round,
          warmUp: ex.isWarmup ?? false,
          weightPercentage: ex.weight ?? 0,
          // Required boolean fields — all default false
          dropSet: false,
          burnout: false,
          spotter: false,
          eccentric: false,
          chains: false,
          flex: false,
          description: '',
        };

        if (movement.countReps) {
          set.prescribedReps = ex.reps ?? 10;
        } else {
          set.prescribedDuration = ex.duration ?? 30;
        }

        sets.push(set);
      });
    }

    blockNumber++;
  }

  return sets;
}
