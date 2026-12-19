import Link from 'next/link';
import { notFound, redirect } from 'next/navigation';
import { contexto, pode } from '@/lib/contexto';
import { supabaseServidor } from '@/lib/supabase';
import { nomeDe, cnpj, data, reais, cnae, numero, type TaxaDevida } from '@/lib/formato';
import { FormAlvara } from './FormAlvara';
import type { Estabelecimento } from '@/lib/tipos';

export const metadata = { title: 'Emitir alvará' };

export default async function EmitirAlvara({
  params, searchParams,
}: { params: Promise<{ id: string }>; searchParams: Promise<{ pedido?: string }> }) {
  const { id } = await params;
  const { pedido: pedidoId } = await searchParams;
  const ctx = await contexto();
  if (!pode.emitirAlvara(ctx.papel)) redirect(`/estabelecimentos/${id}`);
  const sb = await supabaseServidor();
  const { data: e } = await sb.from('v_estabelecimentos').select('*').eq('id', id).eq('municipio_id', ctx.municipio.id).maybeSingle<Estabelecimento>();
  if (!e) notFound();
  if (e.situacao === 'estadual' || e.situacao === 'nao_sujeito') redirect(`/estabelecimentos/${id}`);

  const ano = new Date().getFullYear();
  const [{ data: taxas }, { data: atv }, { data: ultimaInsp }, { data: pedido }, { data: lancs }] = await Promise.all([
    sb.rpc('taxas_devidas', { p_estabelecimento: id }),
    sb.from('cnaes').select('codigo, descricao').eq('codigo', e.cnae_principal ?? '').maybeSingle(),
    sb.from('inspecoes').select('realizada_em, resultado').eq('estabelecimento_id', id)
      .order('realizada_em', { ascending: false }).limit(1).maybeSingle(),
    pedidoId
      ? sb.from('solicitacoes').select('id, protocolo, situacao').eq('id', pedidoId).eq('municipio_id', ctx.municipio.id).eq('estabelecimento_id', id).maybeSingle()
      : sb.from('solicitacoes').select('id, protocolo, situacao').eq('estabelecimento_id', id)
          .in('situacao', ['recebida', 'em_analise', 'pendente', 'vistoria']).limit(1).maybeSingle(),
    sb.from('lancamentos').select('situacao, valor').eq('estabelecimento_id', id).eq('exercicio', ano).neq('situacao', 'cancelado'),
  ]);
  const lancTotal = (lancs ?? []).reduce((t, l) => t + Number(l.valor), 0);
  const lancPagos = (lancs ?? []).filter((l) => l.situacao === 'pago');

  const renovacao = !!e.licenca_id;
  const devidas = (taxas ?? []) as TaxaDevida[];
  const total = devidas.reduce((s, t) => s + Number(t.valor), 0);
  const unidade = devidas.find((t) => t.unidade !== 'R$');
  const valorUnidade = unidade ? Number(unidade.valor) / Number(unidade.quantidade) : null;

  // validade: a partir do vencimento atual (se renovando antes de vencer) ou de hoje
  const hoje = new Date().toISOString().slice(0, 10);
  const base = e.valida_ate && e.valida_ate > hoje ? new Date(e.valida_ate + 'T12:00:00') : new Date();
  base.setMonth(base.getMonth() + ctx.municipio.validade_alvara_meses);
  const sugestao = base.toISOString().slice(0, 10);

  return (
    <div style={{ maxWidth: 720 }}>
      <p className="pequeno" style={{ marginBottom: 14 }}><Link href={`/estabelecimentos/${id}`}>{nomeDe(e)}</Link></p>
      <div className="cabeca">
        <div>
          <h1>{renovacao ? 'Renovar alvará' : 'Emitir alvará'}</h1>
          <p className="apoio">{nomeDe(e)}, CNPJ {cnpj(e.cnpj)}</p>
        </div>
      </div>

      {(!ultimaInsp || ultimaInsp.resultado !== 'satisfatorio') && (
        <p className="aviso info" style={{ marginBottom: 20 }}>
          {ultimaInsp
            ? `A última inspeção (${data(ultimaInsp.realizada_em)}) não foi satisfatória. Confira se as exigências foram cumpridas antes de emitir.`
            : 'Não há inspeção registrada para este estabelecimento. Confira se a vistoria foi feita antes de emitir.'}
        </p>
      )}

      {pedido && (
        <p className="aviso info" style={{ marginBottom: 20 }}>
          Este alvará defere o pedido <Link href={`/pedidos/${pedido.id}`}>{pedido.protocolo}</Link>. O requerente vê a
          decisão no portal.
        </p>
      )}

      <p className={`aviso ${lancs?.length && lancPagos.length === lancs.length ? 'ok' : 'info'}`} style={{ marginBottom: 20 }}>
        {!lancs?.length
          ? `Nenhuma taxa de ${ano} lançada para este estabelecimento. Gere o lançamento em Cobrança (SIA) para o setor de tributos emitir o DAM.`
          : lancPagos.length === lancs.length
            ? `Taxas de ${ano} pagas (${reais(lancTotal)}).`
            : `Taxas de ${ano}: ${lancPagos.length} de ${lancs.length} lançamento(s) pagos. Total lançado ${reais(lancTotal)}.`}
      </p>

      <section className="bloco" style={{ marginBottom: 20 }}>
        <header>
          <div>
            <h2>Taxas devidas</h2>
            <p>
              Pela tabela de taxas de {ctx.municipio.nome}
              {unidade && valorUnidade && `. ${unidade.unidade} ${new Date().getFullYear()}: ${valorUnidade.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL', minimumFractionDigits: 4 })}`}
            </p>
          </div>
        </header>
        <ul className="lista">
          {devidas.map((t) => (
            <li key={t.codigo} className="item" style={{ gridTemplateColumns: '1fr auto' }}>
              <span>
                {t.descricao}
                <span className="mudo pequeno">
                  {' · '}
                  {t.unidade === 'R$' ? 'valor fixo' : `${numero(Number(t.quantidade))} ${t.unidade}`}
                  {t.tabela && ` · Tabela ${t.tabela}, item ${t.item}`}
                </span>
              </span>
              <span className="valor">{reais(Number(t.valor))}</span>
            </li>
          ))}
          {!devidas.length && (
            <li className="vazio">Nenhuma taxa cadastrada para este estabelecimento. Confira a tabela de taxas.</li>
          )}
          <li className="item" style={{ gridTemplateColumns: '1fr auto' }}>
            <strong>Total</strong><strong>{reais(total)}</strong>
          </li>
        </ul>
      </section>

      <FormAlvara
        estabelecimentoId={id}
        solicitacaoId={pedido?.id}
        validade={sugestao}
        atividades={atv ? `${cnae(atv.codigo)} ${atv.descricao}` : ''}
      />
    </div>
  );
}
