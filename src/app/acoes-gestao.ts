'use server';

import { lerCsv } from '@/lib/planilhas';
import { redirect } from 'next/navigation';
import { revalidatePath } from 'next/cache';
import { supabaseServidor } from '@/lib/supabase';
import { contexto, pode } from '@/lib/contexto';
import { arquivosDoForm, enviarArquivos } from '@/lib/arquivos';
import { dadosDoPedido } from './portal/acoes';
import type { ResultadoPedido } from '@/lib/portal';
import type { Estado } from './acoes';

const txt = (f: FormData, k: string, max = 2000) => String(f.get(k) ?? '').trim().slice(0, max);
const limpo = (m?: string) => (m ?? 'Não foi possível concluir.').replace(/^.*?ERROR:\s*/, '');

// ---------------------------------------------------------------- pedidos de licença

/** Pedido recebido no balcão ou transcrito do Empresa Fácil/REDESIM. */
export async function registrarPedidoEquipe(form: FormData): Promise<ResultadoPedido> {
  const ctx = await contexto();
  const arquivos = arquivosDoForm(form);
  if (typeof arquivos === 'string') return { erro: arquivos };
  const sb = await supabaseServidor();
  const { data, error } = await sb.rpc('registrar_solicitacao', { p_municipio: ctx.municipio.id, p: await dadosDoPedido(form) });
  if (error) return { erro: limpo(error.message) };
  const s = data?.[0];
  if (!s) return { erro: 'Não foi possível registrar o pedido.' };
  let aviso: string | undefined;
  if (arquivos.length) {
    const { enviados, falhas } = await enviarArquivos(sb, `${ctx.municipio.id}/solicitacoes/${s.id}`, arquivos);
    if (enviados.length) {
      const { error: e2 } = await sb.from('anexos').insert(enviados.map((a) => ({
        ...a, municipio_id: ctx.municipio.id, solicitacao_id: s.id, enviado_por: ctx.usuario.id,
      })));
      if (e2) aviso = `Pedido registrado, mas os arquivos não foram ligados a ele: ${e2.message}`;
    }
    if (falhas.length) aviso = `Pedido registrado, mas ${falhas.length} arquivo(s) não foram enviados: ${falhas.join(', ')}.`;
  }
  revalidatePath('/pedidos');
  return {
    id: s.id, protocolo: s.protocolo, token: s.token, risco: s.risco, provisoria_ate: s.provisoria_ate,
    codigo_verificacao: s.codigo_verificacao, aviso,
  };
}

export async function tramitarPedido(_: Estado, form: FormData): Promise<Estado> {
  const ctx = await contexto();
  const id = txt(form, 'id', 40);
  const acao = txt(form, 'acao', 30);
  const sb = await supabaseServidor();
  const { data: local } = await sb.from('solicitacoes').select('id').eq('id', id).eq('municipio_id', ctx.municipio.id).maybeSingle();
  if (!local) return { erro: 'Pedido não encontrado neste município.' };
  const { error } = await sb.rpc('tramitar_solicitacao', {
    p_id: id, p_acao: acao, p_texto: txt(form, 'texto') || null, p_prazo: txt(form, 'prazo', 10) || null,
  });
  if (error) return { erro: limpo(error.message) };
  revalidatePath(`/pedidos/${id}`);
  revalidatePath('/pedidos');
  return { ok: 'Feito.' };
}

export async function anexarAoPedido(_: Estado, form: FormData): Promise<Estado> {
  const ctx = await contexto();
  const id = txt(form, 'id', 40);
  const arquivos = arquivosDoForm(form);
  if (typeof arquivos === 'string') return { erro: arquivos };
  if (!arquivos.length) return { erro: 'Escolha um arquivo.' };
  const sb = await supabaseServidor();
  const {data: local} = await sb.from('solicitacoes').select('id').eq('id',id).eq('municipio_id',ctx.municipio.id).maybeSingle();
  if (!local) return {erro:'Registro fora do município ativo.'};
  const { enviados, falhas } = await enviarArquivos(sb, `${ctx.municipio.id}/solicitacoes/${id}`, arquivos);
  if (enviados.length) {
    const { error } = await sb.from('anexos').insert(enviados.map((a) => ({
      ...a, tipo: txt(form, 'tipo', 40) || 'outros', municipio_id: ctx.municipio.id, solicitacao_id: id, enviado_por: ctx.usuario.id,
    })));
    if (error) return { erro: error.message };
  }
  revalidatePath(`/pedidos/${id}`);
  return falhas.length ? { erro: `Não foram enviados: ${falhas.join(', ')}` } : { ok: 'Arquivo anexado.' };
}

// ---------------------------------------------------------------- denúncias

export async function registrarDenunciaEquipe(_: Estado, form: FormData): Promise<Estado> {
  const ctx = await contexto();
  const sb = await supabaseServidor();
  const anonima = form.get('identificar') !== 'sim' && !txt(form, 'nome');
  const { data, error } = await sb.rpc('registrar_denuncia', {
    p_municipio: ctx.municipio.id,
    p: {
      origem: txt(form, 'origem', 20), categoria: txt(form, 'categoria', 30), descricao: txt(form, 'descricao', 4000),
      estabelecimento: txt(form, 'estabelecimento', 200), local: txt(form, 'local', 300), bairro: txt(form, 'bairro', 100),
      cnpj: txt(form, 'cnpj', 30), estabelecimento_id: txt(form, 'estabelecimento_id', 40) || null,
      anonima, nome: txt(form, 'nome', 150), contato: txt(form, 'contato', 150),
    },
  });
  if (error) return { erro: limpo(error.message) };
  const d = data?.[0];
  revalidatePath('/denuncias');
  redirect(`/denuncias/${d.id}?novo=${encodeURIComponent(d.token)}`);
}

export async function tramitarDenuncia(_: Estado, form: FormData): Promise<Estado> {
  const ctx = await contexto();
  const id = txt(form, 'id', 40);
  const sb = await supabaseServidor();
  const {data: local} = await sb.from('denuncias').select('id').eq('id',id).eq('municipio_id',ctx.municipio.id).maybeSingle();
  if (!local) return {erro:'Registro fora do município ativo.'};
  const dados: Record<string, string> = {};
  for (const k of ['responsavel', 'prazo', 'estabelecimento', 'situacao']) if (form.get(k)) dados[k] = txt(form, k, 60);
  const { error } = await sb.rpc('tramitar_denuncia', {
    p_id: id, p_acao: txt(form, 'acao', 30), p_texto: txt(form, 'texto') || null, p_dados: dados,
  });
  if (error) return { erro: limpo(error.message) };
  revalidatePath(`/denuncias/${id}`);
  revalidatePath('/denuncias');
  return { ok: 'Feito.' };
}

// ---------------------------------------------------------------- autos

export async function lavrarAuto(_: Estado, form: FormData): Promise<Estado> {
  const ctx = await contexto();
  if (!pode.fiscalizar(ctx.papel)) return { erro: 'Seu perfil não lavra autos.' };
  const tipo = txt(form, 'tipo', 20);
  const descricao = txt(form, 'descricao', 6000);
  if (!['notificacao', 'infracao', 'interdicao', 'apreensao'].includes(tipo)) return { erro: 'Escolha o tipo.' };
  if (descricao.length < 10) return { erro: 'Descreva as irregularidades constatadas.' };
  const valor = txt(form, 'valor_multa', 20).replace(/\./g, '').replace(',', '.');
  const sb = await supabaseServidor();
  const { data, error } = await sb.from('autos').insert({
    municipio_id: ctx.municipio.id,
    estabelecimento_id: txt(form, 'estabelecimento_id', 40),
    inspecao_id: txt(form, 'inspecao_id', 40) || null,
    tipo, descricao,
    base_legal: txt(form, 'base_legal', 1000) || null,
    prazo: txt(form, 'prazo', 10) || null,
    penalidade: txt(form, 'penalidade', 500) || null,
    valor_multa: valor ? Number(valor) : null,
    recebido_por: txt(form, 'recebido_por', 200) || null,
    testemunhas: txt(form, 'testemunhas', 500) || null,
    lavrado_por: ctx.usuario.id,
  }).select('id').single();
  if (error) return { erro: limpo(error.message) };
  revalidatePath('/', 'layout');
  redirect(`/auto/${data.id}`);
}

export async function andamentoAuto(_: Estado, form: FormData): Promise<Estado> {
  const ctx = await contexto();
  if (!pode.fiscalizar(ctx.papel)) return { erro: 'Sem permissão.' };
  const id = txt(form, 'id', 40);
  const situacao = txt(form, 'situacao', 20);
  const valor = txt(form, 'valor_multa', 20).replace(/\./g, '').replace(',', '.');
  const sb = await supabaseServidor();
  const mudanca: Record<string, unknown> = { situacao, encerrado_motivo: txt(form, 'motivo', 1000) || null };
  if (form.has('penalidade')) mudanca.penalidade = txt(form, 'penalidade', 500) || null;
  if (valor) mudanca.valor_multa = Number(valor);
  const { error } = await sb.from('autos').update(mudanca).eq('id', id).eq('municipio_id',ctx.municipio.id).select('id').single();
  if (error) return { erro: limpo(error.message) };
  revalidatePath(`/auto/${id}`);
  revalidatePath('/prazos');
  return { ok: 'Andamento registrado.' };
}

// ---------------------------------------------------------------- estabelecimento: dados para taxa e SIA

export async function salvarDadosFiscais(_: Estado, form: FormData): Promise<Estado> {
  // área e empregados: toda a equipe (o fiscal corrige o que constatou); inscrição: atendimento e coordenação;
  // porte fixado: só coordenação
  const ctx = await contexto();
  const id = txt(form, 'id', 40);
  const num = (k: string) => {
    const v = txt(form, k, 20).replace(/\./g, '').replace(',', '.');
    return v === '' ? null : Number(v);
  };
  const area = num('area_m2');
  const empregados = num('empregados');
  if ((area !== null && !(area >= 0)) || (empregados !== null && !(Number.isInteger(empregados) && empregados >= 0))) {
    return { erro: 'Área ou número de empregados inválido.' };
  }
  const porte = txt(form, 'porte_visa', 20);
  const mudanca: Record<string, unknown> = { area_m2: area, empregados };
  if (pode.configurar(ctx.papel) || ctx.papel === 'atendimento') {
    mudanca.inscricao_municipal = txt(form, 'inscricao_municipal', 40) || null;
  }
  if (pode.configurar(ctx.papel)) {
    mudanca.porte_visa = ['minimo', 'pequeno', 'medio', 'grande', 'excepcional'].includes(porte) ? porte : null;
  }
  const sb = await supabaseServidor();
  const { error } = await sb.from('estabelecimentos').update(mudanca).eq('id', id).eq('municipio_id', ctx.municipio.id);
  if (error) return { erro: error.message };
  revalidatePath(`/estabelecimentos/${id}`);
  return { ok: 'Dados salvos.' };
}

// ---------------------------------------------------------------- cobrança (SIA)

export async function gerarLancamentos(_: Estado, form: FormData): Promise<Estado> {
  const ctx = await contexto();
  if (!pode.configurar(ctx.papel)) return { erro: 'Só a coordenação gera lançamentos.' };
  const exercicio = Number(txt(form, 'exercicio', 4));
  const situacoes = form.getAll('situacoes').map(String);
  if (!situacoes.length) return { erro: 'Marque ao menos uma situação.' };
  const sb = await supabaseServidor();
  const { data, error } = await sb.rpc('gerar_lancamentos', {
    p_municipio: ctx.municipio.id, p_exercicio: exercicio, p_estabelecimento: txt(form, 'estabelecimento_id', 40) || null,
    p_situacoes: situacoes, p_vencimento: txt(form, 'vencimento', 10) || null, p_origem: txt(form, 'origem', 10) || 'lote',
  });
  if (error) return { erro: limpo(error.message) };
  const r = data?.[0];
  revalidatePath('/cobranca');
  revalidatePath('/estabelecimentos', 'layout');
  if (!r?.lancamentos) return { ok: 'Nada novo a lançar: tudo já estava lançado para este exercício.' };
  return {
    ok: `${r.lancamentos} lançamento(s) de ${r.estabelecimentos} estabelecimento(s), total ${Number(r.valor).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}.`,
  };
}

export async function exportarLote(_: Estado, form: FormData): Promise<Estado> {
  const ctx = await contexto();
  if (!pode.configurar(ctx.papel)) return { erro: 'Só a coordenação exporta.' };
  const exercicio = Number(txt(form, 'exercicio', 4)) || null;
  const sb = await supabaseServidor();
  const nome = `visa-lancamentos-${ctx.municipio.slug}-${new Date().toISOString().slice(0, 10)}.csv`;
  const { data, error } = await sb.rpc('exportar_lancamentos', { p_municipio: ctx.municipio.id, p_exercicio: exercicio, p_arquivo: nome });
  if (error) return { erro: limpo(error.message) };
  revalidatePath('/cobranca');
  redirect(`/cobranca?lote=${data}`);
}

export async function cancelarLancamento(_: Estado, form: FormData): Promise<Estado> {
  const ctx = await contexto();
  const sb = await supabaseServidor();
  const {data: local} = await sb.from('lancamentos').select('id').eq('id',txt(form, 'id', 40)).eq('municipio_id',ctx.municipio.id).maybeSingle();
  if (!local) return {erro:'Registro fora do município ativo.'};
  const { error } = await sb.rpc('cancelar_lancamento', { p_id: txt(form, 'id', 40), p_motivo: txt(form, 'motivo', 500) });
  if (error) return { erro: limpo(error.message) };
  revalidatePath('/cobranca');
  revalidatePath('/estabelecimentos', 'layout');
  return { ok: 'Lançamento cancelado.' };
}

type LinhaRetorno = { linha: number; identificador: string | null; resultado: string; ok: boolean };
export type EstadoRetorno = { erro?: string; resultado?: LinhaRetorno[]; arquivo?: string } | undefined;

/** Lê o arquivo de retorno (CSV com ; ou ,). Colunas reconhecidas pelo cabeçalho. */
export async function importarRetorno(_: EstadoRetorno, form: FormData): Promise<EstadoRetorno> {
  const ctx = await contexto();
  if (!pode.configurar(ctx.papel)) return { erro: 'Só a coordenação registra pagamentos.' };
  const arq = form.get('arquivo');
  if (!(arq instanceof File) || arq.size === 0) return { erro: 'Escolha o arquivo de retorno.' };
  if (arq.size > 5 * 1024 * 1024) return { erro: 'Arquivo grande demais (máximo 5 MB).' };
  const bytes = new Uint8Array(await arq.arrayBuffer());
  let linhas:string[][];
  try{linhas=lerCsv(bytes)}catch{return {erro:'CSV inválido. Confira delimitadores e aspas.'}}
  if(linhas.length<2||linhas.length>20001)return {erro:'Envie entre 1 e 20.000 linhas de pagamento.'};
  const norm = (s: string) => s.normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase().replace(/[^a-z]/g, '');
  const cab = linhas[0].map(norm);
  const col = (...nomes: string[]) => cab.findIndex((c) => nomes.some((n) => c === n || c.includes(n)));
  const iId = col('identificador', 'referencia', 'nossonumero');
  const iValor = col('valorpago', 'valor');
  const iData = col('datapagamento', 'pagoem', 'datapagto', 'data');
  const iDoc = col('documento', 'dam', 'numerodam', 'guia');
  const iCnpj = col('cnpj', 'cpfcnpj');
  const iExerc = col('exercicio', 'ano');
  const iCod = col('codigoreceita', 'receita', 'tributo');
  if (iId < 0 && (iCnpj < 0 || iExerc < 0 || iCod < 0)) {
    return { erro: 'Cabeçalho não reconhecido. A primeira linha precisa ter "identificador" (ou cnpj, exercicio e codigo_receita), "valor_pago" e "data_pagamento".' };
  }
  const dataIso = (v: string) => {
    const m = v.match(/^(\d{2})\/(\d{2})\/(\d{4})/);
    if (m) return `${m[3]}-${m[2]}-${m[1]}`;
    return /^\d{4}-\d{2}-\d{2}/.test(v) ? v.slice(0, 10) : v;
  };
  const valorNum = (v: string) => (v.includes(',') ? v.replace(/\./g, '').replace(',', '.') : v);
  if(iValor<0||iData<0)return {erro:'Informe valor_pago e data_pagamento.'};
  const dados = linhas.slice(1).map((c) => {
    const v = (i: number) => (i >= 0 ? c[i] ?? '' : '');
    return {
      identificador: v(iId) || null, cnpj: v(iCnpj) || null, exercicio: v(iExerc) || null, codigo_receita: v(iCod) || null,
      valor_pago: valorNum(v(iValor)) || null, pago_em: dataIso(v(iData)) || null, documento: v(iDoc) || null,
    };
  });
  const sb = await supabaseServidor();
  const invalida=dados.findIndex(r=>!r.valor_pago||!/^\d+(\.\d{1,2})?$/.test(r.valor_pago)||Number(r.valor_pago)<=0||
    !r.pago_em||!/^\d{4}-\d{2}-\d{2}$/.test(r.pago_em)||!Number.isFinite(Date.parse(r.pago_em))||new Date(r.pago_em).toISOString().slice(0,10)!==r.pago_em||
    (!r.identificador&&(!r.cnpj||!r.codigo_receita||!/^\d{4}$/.test(r.exercicio??''))));
  if(invalida!==-1)return {erro:'Confira a identificação, a data e o valor da linha '+(invalida+2)+'. Nenhum pagamento processado.'};
  const { data, error } = await sb.rpc('registrar_pagamentos', { p_municipio: ctx.municipio.id, p_linhas: dados, p_arquivo: arq.name });
  if (error) return { erro: limpo(error.message) };
  revalidatePath('/cobranca');
  return { resultado: data as LinhaRetorno[], arquivo: arq.name };
}
