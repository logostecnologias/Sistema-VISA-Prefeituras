#!/usr/bin/env node
// Cadastra um novo município na plataforma e cria o primeiro usuário (coordenação).
//
//   node scripts/novo-municipio.mjs --nome "Pinheiro" --uf MA --email coord@pinheiro.ma.gov.br --responsavel "Maria Silva"
//
// O código do município na Receita (TOM) é descoberto automaticamente pelo nome e UF.
// Taxas são copiadas de --copiar-taxas-de <slug> (opcional); depois a coordenação ajusta na tela de Taxas.

import { createInflateRaw } from 'node:zlib';
import { readFile } from 'node:fs/promises';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { randomBytes } from 'node:crypto';

const RAIZ = join(dirname(fileURLToPath(import.meta.url)), '..');
for (const f of ['.env.local', '.env']) {
  try {
    for (const l of (await readFile(join(RAIZ, f), 'utf8')).split(/\r?\n/)) {
      const m = l.match(/^\s*([A-Z0-9_]+)\s*=\s*(.*)\s*$/);
      if (m && !process.env[m[1]]) process.env[m[1]] = m[2].replace(/^["']|["']$/g, '');
    }
  } catch {}
}

const args = process.argv.slice(2);
const arg = (n) => { const i = args.indexOf(n); return i >= 0 ? args[i + 1] : undefined; };
const nome = arg('--nome'), uf = (arg('--uf') || '').toUpperCase(), email = arg('--email');
if (!nome || !uf || !email) {
  console.error('Uso: --nome "Cidade" --uf MA --email coordenacao@... [--responsavel "Nome"] [--copiar-taxas-de slug]');
  process.exit(1);
}

const URL_ = process.env.SUPABASE_URL || process.env.NEXT_PUBLIC_SUPABASE_URL;
const KEY = process.env.SUPABASE_SERVICE_ROLE_KEY;
if (!URL_ || !KEY) { console.error('Defina SUPABASE_URL e SUPABASE_SERVICE_ROLE_KEY'); process.exit(1); }
const H = { apikey: KEY, Authorization: `Bearer ${KEY}`, 'Content-Type': 'application/json' };
async function api(caminho, opts = {}) {
  const r = await fetch(`${URL_}${caminho}`, { ...opts, headers: { ...H, ...(opts.headers || {}) } });
  const txt = await r.text();
  if (!r.ok) throw new Error(`${caminho}: ${r.status} ${txt}`);
  return txt ? JSON.parse(txt) : null;
}

const semAcento = (s) => s.normalize('NFD').replace(/[̀-ͯ]/g, '').toUpperCase().trim();
const slug = semAcento(nome).toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '');

// código TOM pela tabela de municípios da Receita (arquivo pequeno)
async function codigoReceita() {
  const AUTH = 'Basic ' + Buffer.from('YggdBLfdninEJX9:').toString('base64');
  const base = 'https://arquivos.receitafederal.gov.br/public.php/webdav';
  const lista = await (await fetch(base + '/', { method: 'PROPFIND', headers: { Authorization: AUTH, Depth: '1' } })).text();
  const mes = [...lista.matchAll(/webdav\/(\d{4}-\d{2})\//g)].map((m) => m[1]).sort().at(-1);
  const zip = Buffer.from(await (await fetch(`${base}/${mes}/Municipios.zip`, { headers: { Authorization: AUTH } })).arrayBuffer());
  const ini = 30 + zip.readUInt16LE(26) + zip.readUInt16LE(28);
  const csv = await new Promise((ok, erro) => {
    const z = createInflateRaw(); const partes = [];
    z.on('data', (c) => partes.push(c)); z.on('end', () => ok(Buffer.concat(partes).toString('latin1'))); z.on('error', erro);
    z.end(zip.subarray(ini));
  });
  // a tabela da Receita não traz UF; o nome pode repetir entre estados
  const achados = [...csv.matchAll(/"(\d{4})";"([^"]+)"/g)].filter((m) => m[2] === semAcento(nome)).map((m) => m[1]);
  if (achados.length === 1) return achados[0];
  if (arg('--codigo-receita')) return arg('--codigo-receita');
  throw new Error(`Nome "${nome}" ${achados.length ? `aparece com vários códigos (${achados.join(', ')})` : 'não encontrado'} na tabela da Receita. Informe --codigo-receita.`);
}

const codigo = arg('--codigo-receita') || (await codigoReceita());
console.log(`Município ${nome}/${uf}, código Receita ${codigo}, endereço /${slug}`);

const [mun] = await api('/rest/v1/municipios', {
  method: 'POST', headers: { Prefer: 'return=representation' },
  body: JSON.stringify({ slug, nome, uf, codigo_receita: codigo, responsavel_nome: arg('--responsavel') ?? null }),
});

const origem = arg('--copiar-taxas-de');
if (origem) {
  const [o] = await api(`/rest/v1/municipios?slug=eq.${origem}&select=id`);
  const taxas = await api(`/rest/v1/taxas?municipio_id=eq.${o.id}&select=codigo,descricao,aplica_a,cobranca,calculo,valor,riscos`);
  if (taxas.length) await api('/rest/v1/taxas', { method: 'POST', body: JSON.stringify(taxas.map((t) => ({ ...t, municipio_id: mun.id, base_legal: null }))) });
  console.log(`${taxas.length} taxas copiadas de ${origem} (revise os valores pelo Código Tributário local)`);
}

const senha = randomBytes(6).toString('base64url');
const usuario = await api('/auth/v1/admin/users', {
  method: 'POST', body: JSON.stringify({ email, password: senha, email_confirm: true }),
});
await api('/rest/v1/membros', {
  method: 'POST',
  body: JSON.stringify({ user_id: usuario.id, municipio_id: mun.id, papel: 'admin', nome: arg('--responsavel') || email }),
});
console.log(`Usuário ${email} criado com senha provisória: ${senha}`);
console.log('Próximo passo: rodar a importação da Receita para carregar o cadastro.');
