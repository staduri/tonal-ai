import type { Tool } from '@anthropic-ai/sdk/resources/messages.js';
import { searchMovements } from './movements.js';
import { getMuscleReadiness } from './readiness.js';
import {
  getRecentWorkouts,
  estimateWorkoutDuration,
  createWorkout,
} from './workouts.js';
import { previewWorkout } from './preview.js';
import type { ExerciseInput } from '../tonal/convert.js';

// ── Shared exercise schema used across multiple tools ────────────────────────
const exerciseSchema = {
  type: 'object',
  required: ['movementName', 'sets'],
  properties: {
    movementName: {
      type: 'string',
      description: 'Exact movement name from search_movements results',
    },
    sets: { type: 'number', description: 'Number of sets' },
    reps: { type: 'number', description: 'Reps per set (for rep-based movements)' },
    duration: {
      type: 'number',
      description: 'Seconds per set (for duration-based movements like planks)',
    },
    weight: {
      type: 'number',
      description: 'Optional weight percentage 0–100 (Tonal maps this to 1RM)',
    },
    isWarmup: { type: 'boolean' },
    block: {
      type: 'number',
      description:
        'Exercises sharing the same block number are interleaved as a superset. Omit for straight sets.',
    },
    muscleGroups: {
      type: 'array',
      items: { type: 'string' },
      description: 'For preview display only',
    },
  },
} as const;

// ── Tool definitions ─────────────────────────────────────────────────────────
export const tools: Tool[] = [
  {
    name: 'search_movements',
    description:
      'Search the Tonal exercise library. Always call this before selecting exercises so you use exact movement names. Returns name, muscle groups, family (arm position family), and whether it is on-machine.',
    input_schema: {
      type: 'object',
      properties: {
        muscleGroups: {
          type: 'array',
          items: {
            type: 'string',
            enum: [
              'Abs', 'Back', 'Biceps', 'Calves', 'Chest',
              'Forearms', 'Glutes', 'Hamstrings', 'Obliques',
              'Quads', 'Shoulders', 'Triceps',
            ],
          },
          description: 'Filter by primary muscle groups targeted',
        },
        armPosition: {
          type: 'array',
          items: { type: 'string' },
          description:
            'Filter by arm position / movement family. Examples: "Overhead", "Incline", "Flat", "Decline", "Low", "Neutral", "High Pull", "Row". Use this to avoid problematic positions (e.g., exclude "Overhead" for shoulder issues).',
        },
        bodyRegion: {
          type: 'array',
          items: {
            type: 'string',
            enum: ['Upper Body', 'Lower Body', 'Full Body', 'Core'],
          },
        },
        onMachine: {
          type: 'boolean',
          description: 'true = Tonal machine only, false = off-machine only, omit = both',
        },
        pushPull: {
          type: 'array',
          items: { type: 'string' },
          description: 'Movement type filter: "Push", "Pull", "Static", "Hinge", etc.',
        },
        nameQuery: {
          type: 'string',
          description: 'Free-text substring search by movement name',
        },
        limit: {
          type: 'number',
          description: 'Max results (default: 25)',
        },
      },
    },
  },
  {
    name: 'get_muscle_readiness',
    description:
      'Get the user\'s current muscle recovery status. Call this at the start of each session. Returns readiness % per muscle group — anything below 60% should be rested unless the user insists.',
    input_schema: { type: 'object', properties: {} },
  },
  {
    name: 'get_recent_workouts',
    description:
      'Retrieve the user\'s recent Tonal workouts. Use this to avoid repeating muscle groups trained within the last 48 hours.',
    input_schema: {
      type: 'object',
      properties: {
        limit: {
          type: 'number',
          description: 'Number of workouts to retrieve (default: 5)',
        },
      },
    },
  },
  {
    name: 'estimate_workout_duration',
    description:
      'Estimate how long a workout will take. Call this after designing the workout to verify it fits the user\'s time constraint. Adjust set/exercise count if it is too long or short.',
    input_schema: {
      type: 'object',
      required: ['exercises'],
      properties: {
        exercises: {
          type: 'array',
          items: exerciseSchema,
        },
      },
    },
  },
  {
    name: 'preview_workout',
    description:
      'Display the workout plan to the user in the terminal. ALWAYS call this before create_workout. After calling it, ask the user whether to create the workout or make changes.',
    input_schema: {
      type: 'object',
      required: ['title', 'exercises'],
      properties: {
        title: { type: 'string' },
        description: { type: 'string' },
        estimatedDurationMinutes: { type: 'number' },
        exercises: {
          type: 'array',
          items: exerciseSchema,
        },
      },
    },
  },
  {
    name: 'create_workout',
    description:
      'Create the workout on Tonal. Only call this after preview_workout AND after the user explicitly confirms (says "yes", "create it", "go ahead", etc.). Never call this speculatively.',
    input_schema: {
      type: 'object',
      required: ['title', 'exercises'],
      properties: {
        title: { type: 'string' },
        description: { type: 'string' },
        exercises: {
          type: 'array',
          items: exerciseSchema,
        },
      },
    },
  },
];

// ── Dispatcher ───────────────────────────────────────────────────────────────
export async function executeTool(
  name: string,
  input: Record<string, unknown>,
): Promise<string> {
  switch (name) {
    case 'search_movements':
      return searchMovements(input as Parameters<typeof searchMovements>[0]);

    case 'get_muscle_readiness':
      return getMuscleReadiness();

    case 'get_recent_workouts':
      return getRecentWorkouts((input.limit as number | undefined) ?? 5);

    case 'estimate_workout_duration':
      return estimateWorkoutDuration(input.exercises as ExerciseInput[]);

    case 'preview_workout':
      return previewWorkout(
        input as unknown as Parameters<typeof previewWorkout>[0],
      );

    case 'create_workout':
      return createWorkout(
        input.title as string,
        input.exercises as ExerciseInput[],
        input.description as string | undefined,
      );

    default:
      return `Unknown tool: ${name}`;
  }
}
