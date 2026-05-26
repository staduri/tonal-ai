import readline from 'readline';
import Anthropic from '@anthropic-ai/sdk';
import type {
  MessageParam,
  ToolResultBlockParam,
  TextBlockParam,
} from '@anthropic-ai/sdk/resources/messages.js';
import chalk from 'chalk';
import { SYSTEM_PROMPT } from './system-prompt.js';
import { tools, executeTool } from './tools/index.js';

const client = new Anthropic();
const MODEL = 'claude-sonnet-4-6';
const MAX_TOKENS = 4096;

export async function startChat(): Promise<void> {
  const rl = readline.createInterface({
    input: process.stdin,
    output: process.stdout,
  });

  const history: MessageParam[] = [];

  console.log(chalk.bold('What kind of workout are you looking for?'));
  console.log(chalk.dim('Type your request, or "exit" to quit.\n'));

  const ask = () => {
    rl.question(chalk.cyan('You: '), async (userInput) => {
      const trimmed = userInput.trim();

      if (!trimmed) {
        ask();
        return;
      }

      if (trimmed.toLowerCase() === 'exit' || trimmed.toLowerCase() === 'quit') {
        console.log(chalk.dim('\nGoodbye!'));
        rl.close();
        return;
      }

      history.push({ role: 'user', content: trimmed });

      try {
        await runTurn(history);
      } catch (err) {
        const msg = err instanceof Error ? err.message : String(err);
        console.error(chalk.red(`\nError: ${msg}\n`));
      }

      console.log('');
      ask();
    });
  };

  ask();

  // Keep the process alive until readline closes
  await new Promise<void>((resolve) => rl.on('close', resolve));
}

async function runTurn(history: MessageParam[]): Promise<void> {
  process.stdout.write(chalk.bold.blue('\nClaude: '));

  while (true) {
    const stream = client.messages.stream({
      model: MODEL,
      max_tokens: MAX_TOKENS,
      system: [
        {
          type: 'text',
          text: SYSTEM_PROMPT,
          // Enable prompt caching on the system prompt (stable content)
          cache_control: { type: 'ephemeral' },
        } as TextBlockParam & { cache_control: { type: 'ephemeral' } },
      ],
      messages: history,
      tools,
    });

    // Stream text tokens directly to the terminal
    stream.on('text', (text) => process.stdout.write(chalk.white(text)));

    const message = await stream.finalMessage();
    history.push({ role: 'assistant', content: message.content });

    if (message.stop_reason !== 'tool_use') {
      // No more tool calls — turn is complete
      process.stdout.write('\n');
      break;
    }

    // Collect all tool_use blocks and execute them
    const toolResults: ToolResultBlockParam[] = [];

    for (const block of message.content) {
      if (block.type !== 'tool_use') continue;

      process.stdout.write(chalk.dim(`\n  [${block.name}]`));

      let resultText: string;
      try {
        resultText = await executeTool(
          block.name,
          block.input as Record<string, unknown>,
        );
      } catch (err) {
        resultText = `Error: ${err instanceof Error ? err.message : String(err)}`;
        console.error(chalk.red(`\n  Tool error (${block.name}): ${resultText}`));
      }

      toolResults.push({
        type: 'tool_result',
        tool_use_id: block.id,
        content: resultText,
      });
    }

    // Feed tool results back; Claude will continue
    history.push({ role: 'user', content: toolResults });
    process.stdout.write(chalk.bold.blue('\nClaude: '));
  }
}
