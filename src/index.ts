import 'dotenv/config';
import readline from 'readline';
import chalk from 'chalk';
import { TonalClient } from '@dlwiest/ts-tonal-client';
import { setClient, loadMovements } from './tonal/client.js';
import { startChat } from './chat.js';

async function promptLine(question: string): Promise<string> {
  const rl = readline.createInterface({ input: process.stdin, output: process.stdout });
  return new Promise((resolve) => {
    rl.question(question, (answer) => {
      rl.close();
      resolve(answer.trim());
    });
  });
}

function promptPassword(question: string): Promise<string> {
  return new Promise((resolve) => {
    process.stdout.write(question);
    let password = '';

    const handler = (char: string) => {
      if (char === '\r' || char === '\n') {
        process.stdin.setRawMode(false);
        process.stdin.pause();
        process.stdin.removeListener('data', handler);
        process.stdout.write('\n');
        resolve(password);
      } else if (char === '') {
        // Ctrl+C
        console.log('');
        process.exit(0);
      } else if (char === '') {
        // Backspace
        if (password.length > 0) {
          password = password.slice(0, -1);
          process.stdout.write('\b \b');
        }
      } else {
        password += char;
        process.stdout.write('*');
      }
    };

    process.stdin.setRawMode(true);
    process.stdin.resume();
    process.stdin.setEncoding('utf8');
    process.stdin.on('data', handler);
  });
}

async function authenticate(): Promise<TonalClient> {
  const envUsername = process.env.TONAL_USERNAME;
  const envPassword = process.env.TONAL_PASSWORD;

  let username: string;
  let password: string;

  if (envUsername && envPassword) {
    console.log(chalk.dim('Using Tonal credentials from environment.\n'));
    username = envUsername;
    password = envPassword;
  } else {
    console.log(chalk.bold('Sign in to your Tonal account.'));
    console.log(chalk.dim('Credentials are used only for this session and are never stored.\n'));

    username = await promptLine(chalk.cyan('Email: '));
    password = await promptPassword(chalk.cyan('Password: '));
    console.log('');
  }

  while (true) {
    try {
      process.stdout.write(chalk.dim('Connecting to Tonal...'));
      const tonaClient = await TonalClient.create({ username, password });
      console.log(chalk.green(' ✓\n'));
      return tonaClient;
    } catch {
      console.log(chalk.red(' ✗'));
      console.log(chalk.red('Authentication failed. Check your email and password.\n'));

      if (envUsername && envPassword) {
        // Can't prompt interactively when using env vars
        process.exit(1);
      }

      username = await promptLine(chalk.cyan('Email: '));
      password = await promptPassword(chalk.cyan('Password: '));
      console.log('');
    }
  }
}

async function main(): Promise<void> {
  if (!process.env.ANTHROPIC_API_KEY) {
    console.error(
      chalk.red('ANTHROPIC_API_KEY is not set. Add it to your .env file or environment.'),
    );
    process.exit(1);
  }

  console.log(chalk.bold.blue('\n  Tonal AI — AI-powered workout builder\n'));

  const tonaClient = await authenticate();
  setClient(tonaClient);

  process.stdout.write(chalk.dim('Loading exercise library...'));
  await loadMovements();
  console.log(chalk.green(' ✓\n'));

  await startChat();
}

main().catch((err) => {
  console.error(chalk.red('Fatal:'), err instanceof Error ? err.message : String(err));
  process.exit(1);
});
