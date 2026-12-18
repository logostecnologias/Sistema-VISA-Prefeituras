#!/usr/bin/env node
// Importa a base aberta do CNPJ (Receita Federal) para todos os municípios ativos da plataforma.
//
// Uso:
//   node scripts/importar-receita.mjs                 # mês mais recente publicado
//   node scripts/importar-receita.mjs --mes 2026-11
//   node scripts/importar-receita.mjs --so-filtrar    # só baixa e filtra (gera cache), não grava no banco
//
// Variáveis: SUPABASE_URL e SUPABASE_SERVICE_ROLE_KEY (lidas de .env.local se existir).
//
// Como funciona:
//   1. Lê os municípios ativos (codigo_receita) do banco.
//   2. Baixa Estabelecimentos0..9.zip em fluxo, descompacta em memória e guarda só as linhas
//      desses municípios. Nada de zip vai para o disco (cada arquivo tem centenas de MB).
//   3. Baixa Empresas0..9.zip do mesmo jeito para pegar razão social e porte dos CNPJs encontrados.
//   4. Grava/atualiza os estabelecimentos. CNPJs que sumiram da base ficam como estão
//      (a Receita mantém os baixados, com situação 08).
//
// É retomável: o resultado filtrado de cada arquivo fica em .cache-receita/<mes>/ e não é baixado de novo.

import { createInflateRaw } from 'node:zlib';
import { Readable, Transform } from 'node:stream';
import { mkdir, readFile, writeFile, access } from 'node:fs/promises';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const RAIZ = join(dirname(fileURLToPath(import.meta.url)), '..');
const BASE = 'https://arquivos.receitafederal.gov.br/public.php/webdav';
const TOKEN = 'YggdBLfdninEJX9'; // compartilhamento público da Receita (Nextcloud)
const AUTH = 'Basic ' + Buffer.from(TOKEN + ':').toString('base64');

// ---------------------------------------------------------------- utilidades
async function carregarEnv() {
  for (const f of ['.env.local', '.env']) {
    try {
      const txt = await readFile(join(RAIZ, f), 'utf8');
      for (const l of txt.split(/\r?\n/)) {
        const m = l.match(/^\s*([A-Z0-9_]+)\s*=\s*(.*)\s*$/);
        if (m && !process.env[m[1]]) process.env[m[1]] = m[2].replace(/^["']|["']$/g, '');
      }
    } catch {}
  }
}

const args = process.argv.slice(2);
const arg = (n) => { const i = args.indexOf(n); return i >= 0 ? args[i + 1] : undefined; };
const log = (...a) => console.log(new Date().toISOString().slice(11, 19), ...a);

async function existe(p) { try { await access(p); return true; } catch { return false; } }

async function mesMaisRecente() {
  const r = await fetch(BASE + '/', { method: 'PROPFIND', headers: { Authorization: AUTH, Depth: '1' } });
  if (!r.ok) throw new Error(`Receita respondeu ${r.status} ao listar meses`);
  const meses = [...(await r.text()).matchAll(/webdav\/(\d{4}-\d{2})\//g)].map((m) => m[1]).sort();
  if (!meses.length) throw new Error('Nenhum mês publicado encontrado na Receita');
  return meses.at(-1);
}

// Pula o cabeçalho local do zip (um único arquivo, deflate) e entrega os dados comprimidos.
function pularCabecalhoZip() {
  let buf = Buffer.alloc(0), pronto = false;
  return new Transform({
    transform(chunk, _e, cb) {
      if (pronto) return cb(null, chunk);
      buf = Buffer.concat([buf, chunk]);
      if (buf.length < 30) return cb();
      if (buf.readUInt32LE(0) !== 0x04034b50) return cb(new Error('Arquivo não é zip'));
      const metodo = buf.readUInt16LE(8);
      if (metodo !== 8) return cb(new Error(`Compressão ${metodo} não suportada (esperado deflate)`));
      const ini = 30 + buf.readUInt16LE(26) + buf.readUInt16LE(28);
      if (buf.length < ini) return cb();
      pronto = true;
      cb(null, buf.subarray(ini));
    },
  });
}

// Lê um zip da Receita em fluxo e chama onLinha(texto) para cada linha (latin1).
async function lerZip(mes, nome, onLinha, tentativas = 5) {
  for (let t = 1; ; t++) {
    try {
      const r = await fetch(`${BASE}/${mes}/${nome}`, { headers: { Authorization: AUTH } });
      if (!r.ok) throw new Error(`HTTP ${r.status}`);
      const total = Number(r.headers.get('content-length')) || 0;
      let lidos = 0, ultimo = 0, resto = '';
      const dec = new TextDecoder('latin1');
      const corpo = Readable.fromWeb(r.body);
      corpo.on('data', (c) => {
        lidos += c.length;
        if (total && lidos - ultimo > total / 20) { ultimo = lidos; log(`  ${nome} ${Math.round((lidos / total) * 100)}%`); }
      });
      const fluxo = corpo.pipe(pularCabecalhoZip()).pipe(createInflateRaw());
      for await (const pedaco of fluxo) {
        const txt = resto + dec.decode(pedaco, { stream: true });
        const linhas = txt.split('\n');
        resto = linhas.pop();
        for (const l of linhas) onLinha(l);
      }
      if (resto) onLinha(resto);
      return;
    } catch (e) {
      if (t >= tentativas) throw e;
      log(`  ${nome}: falha (${e.message}), tentativa ${t + 1} em ${t * 15}s`);
      await new Promise((ok) => setTimeout(ok, t * 15000));
    }
  }
}

// Parser de uma linha CSV da Receita: campos entre aspas separados por ';'
function campos(linha) {
  const out = []; let i = 0; const n = linha.length;
  while (i < n) {
    if (linha[i] === '"') {
      let v = ''; i++;
      while (i < n) {
        if (linha[i] === '"') { if (linha[i + 1] === '"') { v += '"'; i += 2; continue; } i++; break; }
        v += linha[i++];
      }
      out.push(v);
      while (i < n && linha[i] !== ';') i++;
      i++;
    } else {
      let j = linha.indexOf(';', i); if (j < 0) j = n;
      out.push(linha.slice(i, j).replace(/\r$/, '')); i = j + 1;
    }
  }
  return out;
}

const data = (s) => (s && /^\d{8}$/.test(s) && s !== '00000000' ? `${s.slice(0, 4)}-${s.slice(4, 6)}-${s.slice(6)}` : null);
const limpo = (s) => { const v = (s ?? '').trim().replace(/\s+/g, ' '); return v || null; };
const PORTE = { '00': 'Não informado', '01': 'Microempresa', '03': 'Empresa de pequeno porte', '05': 'Demais' };

// ---------------------------------------------------------------- Supabase (REST, sem dependências)
function cliente() {
  const url = process.env.SUPABASE_URL || process.env.NEXT_PUBLIC_SUPABASE_URL;
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!url || !key) throw new Error('Defina SUPABASE_URL e SUPABASE_SERVICE_ROLE_KEY (ex.: em .env.local)');
  const h = { apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' };
  return {
    async get(caminho) {
      const r = await fetch(`${url}/rest/v1/${caminho}`, { headers: h });
      if (!r.ok) throw new Error(`GET ${caminho}: ${r.status} ${await r.text()}`);
      return r.json();
    },
    async upsert(tabela, linhas, conflito) {
      for (let i = 0; i < linhas.length; i += 500) {
        const lote = linhas.slice(i, i + 500);
        const r = await fetch(`${url}/rest/v1/${tabela}?on_conflict=${conflito}`, {
          method: 'POST',
          headers: { ...h, Prefer: 'resolution=merge-duplicates,return=minimal' },
          body: JSON.stringify(lote),
        });
        if (!r.ok) throw new Error(`upsert ${tabela}: ${r.status} ${await r.text()}`);
      }
    },
    async insert(tabela, linha) {
      const r = await fetch(`${url}/rest/v1/${tabela}`, {
        method: 'POST', headers: { ...h, Prefer: 'return=representation' }, body: JSON.stringify(linha),
      });
      if (!r.ok) throw new Error(`insert ${tabela}: ${r.status} ${await r.text()}`);
      return (await r.json())[0];
    },
    async patch(caminho, corpo) {
      const r = await fetch(`${url}/rest/v1/${caminho}`, { method: 'PATCH', headers: h, body: JSON.stringify(corpo) });
      if (!r.ok) throw new Error(`PATCH ${caminho}: ${r.status} ${await r.text()}`);
    },
  };
}

// ---------------------------------------------------------------- principal
async function main() {
  await carregarEnv();
  const soFiltrar = args.includes('--so-filtrar');
  const mes = arg('--mes') || (await mesMaisRecente());
  const db = soFiltrar ? null : cliente();

  let municipios;
  if (db) municipios = await db.get('municipios?select=id,nome,uf,codigo_receita&ativo=eq.true');
  else municipios = (arg('--codigos') || '0771').split(',').map((c) => ({ id: null, nome: c, uf: arg('--uf') || 'MA', codigo_receita: c }));
  if (!municipios.length) throw new Error('Nenhum município ativo cadastrado');

  const alvo = new Map(municipios.map((m) => [`"${m.uf}";"${m.codigo_receita}"`, m]));
  log(`Mês ${mes}; municípios: ${municipios.map((m) => `${m.nome}/${m.uf} (${m.codigo_receita})`).join(', ')}`);

  const cache = join(RAIZ, '.cache-receita', mes);
  await mkdir(cache, { recursive: true });

  // 1) tabela de CNAEs
  const cnaes = [];
  await lerZip(mes, 'Cnaes.zip', (l) => { const c = campos(l); if (c[0]?.length === 7) cnaes.push({ codigo: c[0], descricao: c[1] }); });
  if (db) { await db.upsert('cnaes', cnaes, 'codigo'); log(`CNAEs: ${cnaes.length}`); }

  // 2) estabelecimentos dos municípios-alvo
  const chaves = [...alvo.keys()];
  for (let i = 0; i <= 9; i++) {
    const arq = join(cache, `estab${i}.json`);
    if (await existe(arq)) { log(`Estabelecimentos${i}: já filtrado`); continue; }
    log(`Estabelecimentos${i}: baixando e filtrando…`);
    const achados = [];
    await lerZip(mes, `Estabelecimentos${i}.zip`, (l) => {
      for (const k of chaves) if (l.includes(k)) { const c = campos(l); if (`"${c[19]}";"${c[20]}"` === k) achados.push(c); break; }
    });
    await writeFile(arq, JSON.stringify(achados));
    log(`Estabelecimentos${i}: ${achados.length} linhas`);
  }
  const estab = [];
  for (let i = 0; i <= 9; i++) estab.push(...JSON.parse(await readFile(join(cache, `estab${i}.json`), 'utf8')));
  const basicos = new Set(estab.map((c) => c[0]));
  log(`Total: ${estab.length} estabelecimentos, ${basicos.size} empresas`);

  // 3) razão social e porte
  const empresas = new Map();
  const arqEmp = join(cache, 'empresas.json');
  if (await existe(arqEmp)) {
    for (const [k, v] of Object.entries(JSON.parse(await readFile(arqEmp, 'utf8')))) empresas.set(k, v);
  }
  for (let i = 0; i <= 9; i++) {
    const marca = join(cache, `emp${i}.ok`);
    if (await existe(marca)) continue;
    log(`Empresas${i}: baixando…`);
    await lerZip(mes, `Empresas${i}.zip`, (l) => {
      const b = l.slice(1, 9);
      if (basicos.has(b)) { const c = campos(l); empresas.set(b, { razao: c[1], porte: c[5], capital: c[4] }); }
    });
    await writeFile(arqEmp, JSON.stringify(Object.fromEntries(empresas)));
    await writeFile(marca, '');
  }

  if (!db) { log(`Filtragem concluída em ${cache}`); return; }

  // 4) gravar por município
  const porMun = new Map();
  for (const c of estab) {
    const m = alvo.get(`"${c[19]}";"${c[20]}"`);
    const emp = empresas.get(c[0]);
    const tel = [c[21], c[22]].filter(Boolean).join(' ').trim();
    const linha = {
      municipio_id: m.id,
      cnpj: c[0] + c[1] + c[2],
      razao_social: limpo(emp?.razao),
      nome_fantasia: limpo(c[4]),
      situacao_receita: c[5] || null,
      data_situacao: data(c[6]),
      data_abertura: data(c[10]),
      matriz: c[3] === '1',
      porte: emp ? PORTE[emp.porte] ?? null : null,
      // capital social ("1000,00"): entra no porte da taxa sanitária (Tabela XXII do CTM) como investimento
      capital_social: emp?.capital ? Number(emp.capital.replace(/\./g, '').replace(',', '.')) || null : null,
      cnae_principal: c[11] || null,
      cnaes_secundarios: (c[12] || '').split(',').map((s) => s.trim()).filter((s) => s.length === 7),
      logradouro: limpo([c[13], c[14]].join(' ')),
      numero: limpo(c[15]),
      complemento: limpo(c[16]),
      bairro: limpo(c[17]),
      cep: (c[18] || '').replace(/\D/g, '').slice(0, 8) || null,
      telefone: tel || null,
      email: limpo(c[27])?.toLowerCase() ?? null,
      origem: 'receita',
      atualizado_receita_em: `${mes}-01`,
    };
    if (!porMun.has(m.id)) porMun.set(m.id, { m, linhas: [] });
    porMun.get(m.id).linhas.push(linha);
  }

  for (const { m, linhas } of porMun.values()) {
    const imp = await db.insert('importacoes', { municipio_id: m.id, fonte: 'receita_cnpj', referencia: mes });
    const antes = new Set((await db.get(`estabelecimentos?select=cnpj&municipio_id=eq.${m.id}&cnpj=not.is.null&limit=100000`)).map((e) => e.cnpj));
    await db.upsert('estabelecimentos', linhas, 'municipio_id,cnpj');
    const novos = linhas.filter((l) => !antes.has(l.cnpj)).length;
    const encerrados = linhas.filter((l) => l.situacao_receita !== '02').length;
    await db.patch(`importacoes?id=eq.${imp.id}`, {
      novos, atualizados: linhas.length - novos, encerrados, concluida_em: new Date().toISOString(),
    });
    log(`${m.nome}/${m.uf}: ${linhas.length} gravados (${novos} novos, ${encerrados} não ativos na Receita)`);
  }
}

main().catch((e) => { console.error('ERRO:', e.message); process.exit(1); });
