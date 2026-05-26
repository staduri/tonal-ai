import type { TonalWorkoutCreateRequest } from '@dlwiest/ts-tonal-client';
import { getClient } from '../tonal/client.js';
import { exercisesToSets, type ExerciseInput } from '../tonal/convert.js';

export async function getRecentWorkouts(limit = 5): Promise<string> {
  const workouts = await getClient().getUserWorkouts(0, limit);

  if (!workouts || workouts.length === 0) {
    return 'No recent workouts found.';
  }

  const lines = workouts.map((w) => {
    const date = w.createdAt
      ? new Date(w.createdAt).toLocaleDateString('en-US', {
          weekday: 'short',
          month: 'short',
          day: 'numeric',
        })
      : 'Unknown date';
    const setCount = w.sets?.length ?? 0;
    return `• ${date}  "${w.title}"  (${setCount} sets)`;
  });

  return `Recent workouts (last ${workouts.length}):\n${lines.join('\n')}`;
}

export async function estimateWorkoutDuration(
  exercises: ExerciseInput[],
): Promise<string> {
  const sets = exercisesToSets(exercises);
  const response = await getClient().estimateWorkoutDuration(sets);

  // duration is in seconds
  const seconds = response.duration ?? 0;
  const minutes = Math.round(seconds / 60);
  return `Estimated workout duration: ~${minutes} minutes (${sets.length} total sets)`;
}

export async function createWorkout(
  title: string,
  exercises: ExerciseInput[],
  description?: string,
): Promise<string> {
  const sets = exercisesToSets(exercises);

  const payload: TonalWorkoutCreateRequest = {
    title,
    sets,
    createdSource: 'WorkoutBuilder',
    ...(description ? { shortDescription: description } : {}),
  };

  const workout = await getClient().createWorkout(payload);
  return `Workout created successfully! "${workout.title}" is now on your Tonal. (ID: ${workout.id})`;
}
