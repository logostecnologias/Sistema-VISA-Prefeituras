import { spawn } from 'node:child_process';
import { existsSync } from 'node:fs';
import { setTimeout as esperar } from 'node:timers/promises';

const endereco = 'http://127.0.0.1:3197/demonstracao';
const disponivel = async () => {
  try {
    const r = await fetch(endereco, { signal: AbortSignal.timeout(3000) });
    return r.ok && (await r.text()).includes('Simulador de taxas');
  } catch { return false; }
};
const abrir = () => {
  console.log(endereco);
  spawn('explorer.exe', [endereco], { windowsHide: true, stdio: 'ignore' }).unref();
};
if (await disponivel()) {
  abrir();
} else {
  const args = ['scripts/demo.mjs'];
  if (!existsSync('.next/BUILD_ID')) args.push('--dev');
  const app = spawn(process.execPath, args, { stdio: 'inherit' });
  console.log('Mantenha esta janela aberta durante a demonstracao.');
  for (let i = 0; i < 45 && app.exitCode === null; i++) {
    await esperar(1000);
    if (await disponivel()) { abrir(); break; }
  }
  if (app.exitCode !== null) process.exitCode = app.exitCode || 1;
}
