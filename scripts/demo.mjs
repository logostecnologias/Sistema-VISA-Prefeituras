import { spawn } from 'node:child_process';
const modo = process.argv.includes('--dev') ? 'dev' : 'start';
const app = spawn(
  process.execPath,
  ['node_modules/next/dist/bin/next', modo, '--hostname', '127.0.0.1', '--port', '3197'],
  {
    stdio: 'inherit',
    env: { ...process.env, VISA_DEMO_LOCAL: '1', NEXT_TELEMETRY_DISABLED: '1' },
  },
);
app.on('exit', (code) => process.exit(code ?? 0));
