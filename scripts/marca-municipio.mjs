#!/usr/bin/env node
/**
 * Envia o brasão e as fotos da cidade de um município para a tela de entrada
 * ({slug}.DOMINIO_BASE). As imagens vão para o armazenamento público "marcas".
 *
 *   node scripts/marca-municipio.mjs scripts/municipios/cururupu.json
 *
 * O JSON (caminhos relativos à pasta dele):
 *   {
 *     "slug": "cururupu",
 *     "brasao": "marcas/cururupu.png",
 *     "fotos": [{ "arquivo": "fotos/cururupu/igreja.jpg", "legenda": "Igreja Matriz", "credito": "Foto: Fulano" }]
 *   }
 * Até 6 fotos. Use só fotos com autorização de uso.
 * Precisa de SUPABASE_URL e SUPABASE_SERVICE_ROLE_KEY (.env.local) e da migration 20261211000005.
 */
import fs from 'node:fs';
import path from 'node:path';

for (const arq of ['.env.local', '.env']) {
  if (!fs.existsSync(arq)) continue;
  for (const l of fs.readFileSync(arq, 'utf8').split(/\r?\n/)) {
    const i = l.indexOf('=');
    if (i > 0 && !l.startsWith('#') && !process.env[l.slice(0, i).trim()]) process.env[l.slice(0, i).trim()] = l.slice(i + 1).trim();
  }
}
const BASE = process.env.SUPABASE_URL || process.env.NEXT_PUBLIC_SUPABASE_URL;
const KEY = process.env.SUPABASE_SERVICE_ROLE_KEY;
const falhar = (...m) => { console.error(...m); process.exit(1); };
if (!BASE || !KEY) falhar('Defina SUPABASE_URL e SUPABASE_SERVICE_ROLE_KEY no .env.local');

const arquivo = process.argv[2] ?? falhar('Uso: node scripts/marca-municipio.mjs caminho/do/municipio.json');
const pasta = path.dirname(path.resolve(arquivo));
const dados = JSON.parse(fs.readFileSync(arquivo, 'utf8'));
const H = { apikey: KEY, Authorization: `Bearer ${KEY}` };
const TIPOS = { '.png': 'image/png', '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.webp': 'image/webp', '.svg': 'image/svg+xml' };

const r = await fetch(`${BASE}/rest/v1/municipios?slug=eq.${encodeURIComponent(dados.slug)}&select=id,nome`, { headers: H });
const [mun] = await r.json();
if (!mun) falhar(`Município com slug "${dados.slug}" não encontrado.`);

async function enviar(relativo, nomeDestino) {
  const local = path.join(pasta, relativo);
  if (!fs.existsSync(local)) falhar('Arquivo não encontrado:', local);
  const ext = path.extname(local).toLowerCase();
  const destino = `${mun.id}/${nomeDestino}${ext}`;
  const up = await fetch(`${BASE}/storage/v1/object/marcas/${destino}`, {
    method: 'POST',
    headers: { ...H, 'Content-Type': TIPOS[ext] ?? 'application/octet-stream', 'x-upsert': 'true' },
    body: fs.readFileSync(local),
  });
  if (!up.ok) falhar(`Erro ao enviar ${relativo} (a migration 20261211000005 já foi rodada?):`, up.status, await up.text());
  return `${BASE}/storage/v1/object/public/marcas/${destino}?v=${Date.now()}`;
}

const mudar = {};
if (dados.brasao) mudar.brasao_url = await enviar(dados.brasao, 'brasao');
if (dados.fotos?.length) {
  mudar.fotos_entrada = [];
  for (const [i, f] of dados.fotos.slice(0, 6).entries()) {
    mudar.fotos_entrada.push({ url: await enviar(f.arquivo, `entrada-${i + 1}`), legenda: f.legenda ?? null, credito: f.credito ?? null });
  }
}
if (!Object.keys(mudar).length) falhar('Nada para enviar: informe "brasao" e/ou "fotos".');

const u = await fetch(`${BASE}/rest/v1/municipios?id=eq.${mun.id}`, {
  method: 'PATCH', headers: { ...H, 'Content-Type': 'application/json', Prefer: 'return=minimal' }, body: JSON.stringify(mudar),
});
if (!u.ok) falhar('Erro ao salvar no município:', u.status, await u.text());
console.log(`${mun.nome}: ${mudar.brasao_url ? 'brasão' : ''}${mudar.brasao_url && mudar.fotos_entrada ? ' e ' : ''}${mudar.fotos_entrada ? `${mudar.fotos_entrada.length} foto(s)` : ''} atualizado(s).`);
