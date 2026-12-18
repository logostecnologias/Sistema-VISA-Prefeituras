import {contexto,pode} from '@/lib/contexto';
import { supabaseServidor } from '@/lib/supabase';

/**
 * Arquivo do lote para o sistema de arrecadação (SIA): CSV com ponto e vírgula, UTF-8 com BOM
 * (abre direto no Excel). Uma linha por lançamento; "identificador" volta no arquivo de retorno.
 */
export async function GET(_: Request, ctx: { params: Promise<{ lote: string }> }) {
  const { lote } = await ctx.params;
  const sb = await supabaseServidor();
  const { data: u } = await sb.auth.getUser();
  if (!u.user) return new Response('Não autorizado', { status: 401 });
  const ctxUsuario=await contexto();
  if(!pode.configurar(ctxUsuario.papel))return new Response('Acesso restrito',{status:403});
  const { data: l } = await sb.from('lotes_arrecadacao').select('id, arquivo, municipio_id').eq('municipio_id',ctxUsuario.municipio.id).eq('tipo','exportacao').eq('id', lote).maybeSingle();
  if (!l) return new Response('Lote não encontrado', { status: 404 });

  const linhas: Record<string, unknown>[] = [];
  for (let de = 0; ; de += 1000) {
    const { data, error } = await sb.from('lancamentos')
      .select('identificador, exercicio, codigo_receita, codigo, descricao, base_legal, tabela, item, porte, quantidade, unidade, valor, vencimento, estabelecimentos(cnpj, inscricao_municipal, razao_social, nome_fantasia, logradouro, numero, complemento, bairro, cep)')
      .eq('lote_id', lote).order('identificador').range(de, de + 999);
    if (error) return new Response(error.message, { status: 500 });
    linhas.push(...(data ?? []));
    if (!data || data.length < 1000) break;
  }

  const campos = ['identificador', 'exercicio', 'cnpj', 'inscricao_municipal', 'razao_social', 'nome_fantasia', 'logradouro',
    'numero', 'complemento', 'bairro', 'cep', 'codigo_receita', 'codigo_taxa', 'descricao', 'base_legal', 'porte',
    'quantidade', 'unidade', 'valor', 'vencimento'];
  const cel = (v: unknown) => {
    const txt = v === null || v === undefined ? '' : String(v);
    const s = /^[\s]*[=+@-]/.test(txt) ? "'"+txt : txt;
    return /[;"\n\r]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
  };
  const brl = (n: unknown) => (n === null || n === undefined ? '' : Number(n).toFixed(2).replace('.', ','));
  const corpo = linhas.map((r) => {
    const e = (r.estabelecimentos ?? {}) as Record<string, unknown>;
    const v: Record<string, unknown> = {
      identificador: r.identificador, exercicio: r.exercicio, cnpj: e.cnpj, inscricao_municipal: e.inscricao_municipal,
      razao_social: e.razao_social, nome_fantasia: e.nome_fantasia, logradouro: e.logradouro, numero: e.numero,
      complemento: e.complemento, bairro: e.bairro, cep: e.cep, codigo_receita: r.codigo_receita, codigo_taxa: r.codigo,
      descricao: r.descricao, base_legal: r.base_legal, porte: r.porte,
      quantidade: r.quantidade === null ? '' : String(r.quantidade).replace('.', ','), unidade: r.unidade,
      valor: brl(r.valor), vencimento: r.vencimento ? String(r.vencimento).split('-').reverse().join('/') : '',
    };
    return campos.map((c) => cel(v[c])).join(';');
  });
  const csv = '﻿' + [campos.join(';'), ...corpo].join('\r\n') + '\r\n';
  const nome = (l.arquivo ?? `visa-lancamentos-${lote}.csv`).replace(/[^\w.-]/g, '_');
  return new Response(csv, {
    headers: { 'Content-Type': 'text/csv; charset=utf-8', 'Content-Disposition': `attachment; filename="${nome}"` },
  });
}
