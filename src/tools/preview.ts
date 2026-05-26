import chalk from 'chalk';
import type { ExerciseInput } from '../tonal/convert.js';

interface PreviewInput {
  title: string;
  description?: string;
  estimatedDurationMinutes?: number;
  exercises: Array<
    ExerciseInput & { muscleGroups?: string[]; notes?: string }
  >;
}

export function previewWorkout(input: PreviewInput): string {
  const { title, description, estimatedDurationMinutes, exercises } = input;
  const width = 58;
  const line = '─'.repeat(width);

  const header = [
    '',
    chalk.bold.cyan(`  ${title.toUpperCase()}`),
    description ? chalk.dim(`  ${description}`) : null,
    estimatedDurationMinutes
      ? chalk.dim(`  ⏱  ~${estimatedDurationMinutes} min`)
      : null,
    `  ${chalk.dim(line)}`,
  ]
    .filter(Boolean)
    .join('\n');

  // Track supersets for visual grouping
  const blockSeen = new Set<number>();
  const rows: string[] = [];

  exercises.forEach((ex, i) => {
    const isSuperset = ex.block !== undefined;
    const blockStart = isSuperset && !blockSeen.has(ex.block!);

    if (blockStart) {
      blockSeen.add(ex.block!);
      rows.push(chalk.dim('  ┌ superset'));
    }

    const num = chalk.dim(`${String(i + 1).padStart(2)}.`);
    const name = chalk.white(ex.movementName.padEnd(28));

    let prescription = '';
    if (ex.reps) {
      prescription = `${ex.sets} × ${ex.reps}`;
    } else if (ex.duration) {
      prescription = `${ex.sets} × ${ex.duration}s`;
    } else {
      prescription = `${ex.sets} sets`;
    }

    const tag = ex.isWarmup ? chalk.yellow(' [warm-up]') : '';
    const muscles = ex.muscleGroups?.length
      ? chalk.dim(`  ${ex.muscleGroups.join(', ')}`)
      : '';

    const prefix = isSuperset ? chalk.dim('  │ ') : '     ';
    rows.push(`${prefix}${num} ${name} ${chalk.green(prescription)}${tag}${muscles}`);

    const isLastInBlock =
      isSuperset &&
      (i === exercises.length - 1 || exercises[i + 1]?.block !== ex.block);
    if (isLastInBlock) {
      rows.push(chalk.dim('  └─────'));
    }
  });

  const footer = chalk.dim(`  ${line}`);

  const output = [header, ...rows, footer, ''].join('\n');

  // Print directly to terminal so the user sees it regardless of tool result handling
  process.stdout.write(output);

  // Return a compact summary for Claude to reference in its response
  const summary = exercises
    .map((ex) => {
      const rx = ex.reps ? `${ex.sets}×${ex.reps}` : ex.duration ? `${ex.sets}×${ex.duration}s` : `${ex.sets} sets`;
      return `${ex.movementName} ${rx}`;
    })
    .join(', ');

  return `Preview shown to user. Workout: ${title}${estimatedDurationMinutes ? ` (~${estimatedDurationMinutes} min)` : ''}. Exercises: ${summary}. Ask the user if they'd like to create this workout on their Tonal.`;
}
