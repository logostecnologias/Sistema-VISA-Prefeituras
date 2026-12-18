import {Exportar} from '@/components/Exportar';
import {hojeLocal,somarData} from '@/lib/veiculos';
import Link from 'next/link';
import { contexto, pode } from '@/lib/contexto';
import { supabaseServidor } from '@/lib/supabase';
import { reais, numero, data as formatarData, dataHora, SITUACAO_LANCAMENTO } from '@/lib/formato';
import { FormAcao } from '@/components/FormAcao';
import { exportarLote } from '@/app/acoes-gestao';
import { FormRetorno } from './FormRetorno';
import { FormGerar } from './FormGerar';

export const metadata = { title: 'Cobrança (SIA)' };

export default async function Cobranca({ searchParams }: { searchParams: Promise<{ ano?: string; lote?: string }> }) {
  const { ano: anoParam, lote } = await searchParams;
  const ctx = await contexto();
  const sb = await supabaseServidor();
  const m = ctx.municipio.id;
  const ano = Number(anoParam) || new Date().getFullYear();
  const coord = pode.configurar(ctx.papel);

  const resumo: Record<string, { n: number; valor: number }> = {};
  const relatorio:(string|number|null)[][]=[];
  let vencidos=0,recebido=0,lancado=0;
  const dia=hojeLocal();
  for (let de = 0; ; de += 1000) {
    const { data,error } = await sb.from('lancamentos').select('id,identificador,descricao,situacao, valor, valor_pago,vencimento,pago_em').order('id').eq('municipio_id', m).eq('exercicio', ano)
      .range(de, de + 999);
    if(error)return <p className="aviso erro">Não foi possível conferir os lançamentos. Tente novamente.</p>;
    for (const l of data ?? []) {
      const cents=Math.round(Number(l.valor)*100);
      const pago=l.situacao==='pago'?Math.round(Number(l.valor_pago??l.valor)*100):0;
      if(l.situacao!=='cancelado')lancado+=cents;
      recebido+=pago;
      if(['pendente','exportado'].includes(l.situacao)&&l.vencimento&&l.vencimento<dia)vencidos+=cents;
      relatorio.push([l.identificador,l.descricao,l.situacao,formatarData(l.vencimento),cents/100,formatarData(l.pago_em),pago/100]);
      const r = (resumo[l.situacao] ??= { n: 0, valor: 0 });
      r.n += 1;
      r.valor += Number(l.situacao === 'pago' ? l.valor_pago ?? l.valor : l.valor);
    }
    if (!data || data.length < 1000) break;
  }
  const [{ data: lotes }, { data: semCodigo }, { count: semInscricao }] = await Promise.all([
    sb.from('lotes_arrecadacao').select('*').eq('municipio_id', m).order('criado_em', { ascending: false }).limit(20),
    sb.from('taxas').select('codigo, descricao').eq('municipio_id', m).eq('ativa', true).is('codigo_receita', null)
      .in('tipo', ['licenca', 'fiscalizacao']),
    sb.from('v_estabelecimentos').select('id', { count: 'exact', head: true }).eq('municipio_id', m)
      .in('situacao', ['em_dia', 'vencendo', 'vencido', 'sem_alvara', 'provisorio']).is('inscricao_municipal', null),
  ]);
  const sistema = (ctx.municipio as { sistema_arrecadacao?: string | null }).sistema_arrecadacao ?? 'sistema de arrecadação da prefeitura';
  const venc = somarData(dia,0,ctx.municipio.vencimento_dias??30);

  return (
    <>
      <div className="cabeca">
        <div>
          <h1>Cobrança das taxas</h1>
          <p className="apoio">
            O sistema calcula as taxas de cada estabelecimento. O {sistema} emite o DAM e recebe o pagamento. A troca é
            por arquivo: exporte os lançamentos, o setor de tributos importa e devolve o arquivo dos pagos.
          </p>
        </div>
        <nav className="pilulas">
          {[ano - 1, ano, ano + 1].map((a) => (
            <Link key={a} href={`/cobranca?ano=${a}`} aria-current={a === ano ? 'true' : undefined}>{a}</Link>
          ))}
        </nav>
      </div>

      <section className="visa-relatorio" style={{marginBottom:18}}>
        <Exportar arquivo={'arrecadacao-'+ano} abas={[{nome:'Resumo',cabecalho:['Exercício','Lançado (R$)','Recebido (R$)','Vencido em aberto (R$)'],linhas:[[ano,lancado/100,recebido/100,vencidos/100]]},{nome:'Lançamentos',cabecalho:['Referência','Descrição','Situação','Vencimento','Valor (R$)','Pagamento','Pago (R$)'],linhas:relatorio}]}/>
        <div className="numeros"><div><span>Lançado sem cancelamentos</span><b>{reais(lancado/100)}</b></div><div><span>Recebido</span><b>{reais(recebido/100)}</b></div><div><span>Vencido em aberto</span><b>{reais(vencidos/100)}</b></div></div>
        <p className="pequeno mudo">Intercâmbio em CSV genérico. Confirme o formato com a equipe do SIA antes do envio.</p>
      </section>
      {lote && (
        <p className="aviso ok" style={{ marginBottom: 18 }}>
          Lote exportado. <a href={`/cobranca/exportar/${lote}`}>Baixar o arquivo</a> e entregar ao setor de tributos.
        </p>
      )}

      <div className="numeros">
        {(['pendente', 'exportado', 'pago', 'cancelado'] as const).map((s) => (
          <div key={s}>
            <span>{SITUACAO_LANCAMENTO[s]}</span>
            <b>{reais(resumo[s]?.valor ?? 0)}</b>
            <span>{numero(resumo[s]?.n ?? 0)} lançamento(s)</span>
          </div>
        ))}
      </div>

      {(semCodigo?.length || (semInscricao ?? 0) > 0) ? (
        <div className="aviso info" style={{ marginBottom: 20, display: 'grid', gap: 6 }}>
          {semCodigo && semCodigo.length > 0 && (
            <span>
              {semCodigo.length} taxa(s) sem o código de receita do SIA. Peça os códigos ao setor de tributos e preencha em{' '}
              <Link href="/taxas">Taxas e receita</Link>. Sem eles, o arquivo sai com a coluna vazia.
            </span>
          )}
          {(semInscricao ?? 0) > 0 && (
            <span>
              {numero(semInscricao ?? 0)} estabelecimento(s) sujeitos sem inscrição municipal. O SIA pode localizar pelo
              CNPJ; se exigir a inscrição, preencha na ficha de cada um.
            </span>
          )}
        </div>
      ) : null}

      <div className="grade-2 sem-imprimir">
        <div style={{ display: 'grid', gap: 20 }}>
          {coord && (
            <section className="bloco">
              <header><div><h2>1. Gerar lançamentos de {ano}</h2><p>Taxas de licença e fiscalização de cada estabelecimento. Não duplica o que já foi lançado.</p></div></header>
              <div className="corpo">
                <FormGerar ano={ano} vencimento={venc} />
              </div>
            </section>
          )}

          {coord && (
            <section className="bloco">
              <header><div><h2>2. Exportar para o SIA</h2><p>{numero(resumo.pendente?.n ?? 0)} lançamento(s) a exportar.</p></div></header>
              <div className="corpo">
                <FormAcao acao={exportarLote} ocultos={{ exercicio: String(ano) }} botao="Exportar lançamentos pendentes" />
                <p className="pequeno mudo" style={{ marginTop: 10 }}>
                  Gera um CSV (separado por ponto e vírgula) com CNPJ, inscrição municipal, código de receita, valor e
                  vencimento. Os lançamentos passam para &quot;Enviado ao SIA&quot;.
                </p>
              </div>
            </section>
          )}

          {coord && (
            <section className="bloco">
              <header><div><h2>3. Registrar pagamentos</h2><p>Arquivo de retorno do SIA ou do banco, em CSV.</p></div></header>
              <div className="corpo"><FormRetorno /></div>
            </section>
          )}
        </div>

        <section className="bloco">
          <header><h2>Arquivos</h2></header>
          <ul className="lista">
            {(lotes ?? []).map((l) => (
              <li key={l.id} className="item" style={{ gridTemplateColumns: '1fr auto' }}>
                <span>
                  <span className="nome">{l.tipo === 'exportacao' ? 'Exportação' : 'Retorno'} · {dataHora(l.criado_em)}</span>
                  <span className="meta" style={{ display: 'block' }}>
                    {numero(l.quantidade)} lançamento(s) · {reais(Number(l.valor_total))}{l.arquivo && ` · ${l.arquivo}`}
                  </span>
                </span>
                {l.tipo === 'exportacao' && <a className="pequeno" href={`/cobranca/exportar/${l.id}`}>Baixar</a>}
              </li>
            ))}
            {!lotes?.length && <li className="vazio">Nenhum arquivo ainda.</li>}
          </ul>
        </section>
      </div>
    </>
  );
}
