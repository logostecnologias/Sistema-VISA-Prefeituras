import Link from 'next/link';
import { notFound } from 'next/navigation';
import { contexto, pode } from '@/lib/contexto';
import { supabaseServidor } from '@/lib/supabase';
import {
  cnpj, cnae, data, nomeDe, endereco, SITUACAO, SITUACAO_RECEITA, RESULTADO_INSPECAO, RISCO, PORTE, diasAte, numero,
} from '@/lib/formato';
import { Selo, MarcaRisco } from '@/components/Selo';
import { marcarRisco } from '@/app/acoes';
import { salvarDadosFiscais, cancelarLancamento, gerarLancamentos } from '@/app/acoes-gestao';
import { FormAcao } from '@/components/FormAcao';
import { TIPO_AUTO, SITUACAO_AUTO, SITUACAO_PEDIDO, SITUACAO_LANCAMENTO, reais } from '@/lib/formato';
import type { Estabelecimento, Risco } from '@/lib/tipos';

export default async function Ficha({
  params, searchParams,
}: { params: Promise<{ id: string }>; searchParams: Promise<{ registrado?: string }> }) {
  const { id } = await params;
  const { registrado } = await searchParams;
  const ctx = await contexto();
  const sb = await supabaseServidor();

  const { data: e } = await sb.from('v_estabelecimentos').select('*').eq('id', id).eq('municipio_id', ctx.municipio.id).maybeSingle<Estabelecimento>();
  if (!e || e.municipio_id!==ctx.municipio.id) notFound();

  const codigos = [e.cnae_principal, ...e.cnaes_secundarios].filter(Boolean) as string[];
  const ano = new Date().getFullYear();
  const [{ data: cnaes }, { data: padrao }, { data: locais }, { data: licencas }, { data: inspecoes }, { data: denuncias },
    { data: autos }, { data: pedidos }, { data: lancamentos }] =
    await Promise.all([
      sb.from('cnaes').select('codigo, descricao').in('codigo', codigos),
      sb.from('cnae_risco').select('prefixo, risco, competencia'),
      sb.from('cnae_risco_municipio').select('cnae, risco, competencia').eq('municipio_id', ctx.municipio.id).in('cnae', codigos),
      sb.from('licencas').select('id, numero, ano, emitida_em, valida_ate, situacao').eq('estabelecimento_id', id)
        .order('emitida_em', { ascending: false }),
      sb.from('inspecoes').select('id, realizada_em, motivo, resultado, exigencias, prazo_exigencias, observacoes, fotos')
        .eq('estabelecimento_id', id).order('realizada_em', { ascending: false }),
      sb.from('denuncias').select('id, protocolo, descricao, recebida_em, situacao').eq('estabelecimento_id', id)
        .order('recebida_em', { ascending: false }),
      sb.from('autos').select('id, tipo, numero, lavrado_em, situacao, prazo, defesa_ate').eq('estabelecimento_id', id)
        .order('lavrado_em', { ascending: false }),
      sb.from('solicitacoes').select('id, protocolo, recebida_em, situacao, tipo').eq('estabelecimento_id', id)
        .order('recebida_em', { ascending: false }),
      sb.from('lancamentos').select('id, identificador, exercicio, descricao, valor, situacao, pago_em, documento_arrecadacao')
        .eq('estabelecimento_id', id).order('exercicio', { ascending: false }).order('identificador'),
    ]);

  const riscoDe = (c: string): Risco =>
    (locais?.find((l) => l.cnae === c)?.risco as Risco) ??
    ((padrao ?? []).filter((p) => c.startsWith(p.prefixo)).sort((a, b) => b.prefixo.length - a.prefixo.length)[0]
      ?.risco as Risco) ?? 'nao_sujeito';
  const estadual = (c: string) =>
    riscoDe(c) !== 'nao_sujeito' &&
    (locais?.find((l) => l.cnae === c)?.competencia ??
      (padrao ?? []).filter((p) => c.startsWith(p.prefixo)).sort((a, b) => b.prefixo.length - a.prefixo.length)[0]
        ?.competencia) === 'estado';

  const detalheSelo =
    e.situacao === 'em_dia' || e.situacao === 'vencendo' ? `até ${data(e.valida_ate)}`
    : e.situacao === 'vencido' ? `desde ${data(e.valida_ate)}` : undefined;

  // histórico unificado
  const aberto = pedidos?.find(p=>['recebida','em_analise','pendente','vistoria'].includes(p.situacao));
  const {data:anteriores}=await sb.from('alvaras_anteriores').select('numero,emitido,validade').eq('municipio_id',ctx.municipio.id).eq('estabelecimento_id',id);
  const eventos = [
    ...(anteriores??[]).map(l=>({quando:l.emitido,tipo:'alvara' as const,
      texto:'Histórico importado • nº '+l.numero+' • validade '+data(l.validade),href:undefined})),
    ...(licencas ?? []).map((l) => ({
      quando: l.emitida_em, tipo: 'alvara' as const,
      texto: `Alvará nº ${l.numero}/${l.ano} emitido, válido até ${data(l.valida_ate)}${l.situacao === 'cancelada' ? ' (cancelado)' : ''}`,
      href: `/alvara/${l.id}`,
    })),
    ...(inspecoes ?? []).map((i) => ({
      quando: i.realizada_em, tipo: 'inspecao' as const,
      texto: `Inspeção: ${RESULTADO_INSPECAO[i.resultado] ?? i.resultado}${i.exigencias ? `. Exigências: ${i.exigencias}` : ''}${i.prazo_exigencias ? ` (prazo ${data(i.prazo_exigencias)})` : ''}`,
      href: undefined as string | undefined,
    })),
    ...(denuncias ?? []).map((d) => ({
      quando: d.recebida_em, tipo: 'denuncia' as const, texto: `Denúncia ${d.protocolo ?? ''} (${d.situacao}): ${d.descricao}`,
      href: `/denuncias/${d.id}`,
    })),
    ...(autos ?? []).map((a) => ({
      quando: a.lavrado_em, tipo: 'auto' as const,
      texto: `${TIPO_AUTO[a.tipo]?.titulo ?? 'Auto'} nº ${a.numero} (${SITUACAO_AUTO[a.situacao]?.toLowerCase()})`,
      href: `/auto/${a.id}`,
    })),
    ...(pedidos ?? []).map((p) => ({
      quando: p.recebida_em, tipo: 'pedido' as const,
      texto: `Pedido de licença ${p.protocolo}: ${SITUACAO_PEDIDO[p.situacao]?.toLowerCase()}`,
      href: `/pedidos/${p.id}`,
    })),
  ].sort((a, b) => b.quando.localeCompare(a.quando));

  const sujeito = e.situacao !== 'nao_sujeito';
  const municipal = sujeito && e.situacao !== 'estadual';

  return (
    <>
      <p className="pequeno" style={{ marginBottom: 14 }}>
        <Link href="/estabelecimentos">Estabelecimentos</Link>
      </p>

      {registrado && <p className="aviso ok" role="status" style={{ marginBottom: 20 }}>Inspeção registrada.</p>}

      <div className="ficha-topo">
        <div className="titulos">
          <h1>{nomeDe(e)}</h1>
          {e.nome_fantasia && e.razao_social && <p className="razao">{e.razao_social}</p>}
          <p className="mudo pequeno" style={{ marginTop: 8 }}>
            {SITUACAO[e.situacao].frase}
            {e.situacao === 'vencendo' && e.valida_ate && `: faltam ${diasAte(e.valida_ate)} dias`}
            {e.dias_irregular > 0 && `: irregular há ${numero(e.dias_irregular)} dias`}
            {e.denuncias_abertas > 0 && `. ${e.denuncias_abertas} denúncia(s) em aberto`}
          </p>
          <div className="acoes">
            {sujeito && pode.fiscalizar(ctx.papel) && (
              <Link className="botao" href={`/estabelecimentos/${e.id}/inspecao`+(aberto?'?pedido='+aberto.id:'')}>Registrar inspeção</Link>
            )}
            {municipal && e.situacao !== 'encerrado' && pode.emitirAlvara(ctx.papel) && (
              <Link className="botao secundario" href={aberto?'/pedidos/'+aberto.id:`/estabelecimentos/${e.id}/alvara`}>
                {aberto ? 'Resolver pedido' : e.licenca_id ? 'Renovar alvará' : 'Emitir alvará'}
              </Link>
            )}
            {aberto ? <Link className="botao secundario" href={'/pedidos/'+aberto.id}>{aberto.protocolo}</Link> :
              e.cnpj && <Link className="botao secundario" href={'/pedidos/novo?empresa='+e.id}>Iniciar regularização</Link>}
            {e.licenca_id && <Link className="botao secundario" href={`/alvara/${e.licenca_id}`}>Ver alvará</Link>}
            {pode.fiscalizar(ctx.papel) && (
              <Link className="botao secundario" href={`/estabelecimentos/${e.id}/auto`}>Lavrar auto</Link>
            )}
            <Link className="botao secundario" href={`/veiculos?empresa=${e.id}`}>Veículos</Link>
            {ctx.municipio.slug==='cururupu' && <Link className="botao secundario" href={`/taxas/simulador?id=${e.id}`}>Simular minuta</Link>}
            <Link className="botao secundario" href={`/denuncias/nova?estabelecimento=${e.id}`}>Registrar denúncia</Link>
          </div>
          {e.situacao === 'provisorio' && e.provisoria_ate && (
            <p className="aviso info" style={{ marginTop: 14 }}>
              Licença provisória por autodeclaração até {data(e.provisoria_ate)}.{' '}
              {e.provisoria_solicitacao_id && <Link href={`/pedidos/${e.provisoria_solicitacao_id}`}>Abrir o pedido</Link>}
            </p>
          )}
        </div>
        <Selo situacao={e.situacao} municipio={ctx.municipio.nome} uf={ctx.municipio.uf} detalhe={detalheSelo} animar={!!registrado} />
      </div>

      <div className="grade-2">
        <div style={{ display: 'grid', gap: 20 }}>
          <section className="bloco">
            <header><h2>Cadastro</h2><p>Fonte: {e.origem === 'receita' ? 'Receita Federal' : 'cadastro da equipe'}</p></header>
            <div className="corpo">
              <dl className="dados">
                <dt>CNPJ</dt><dd>{cnpj(e.cnpj) || '—'}</dd>
                <dt>Situação na Receita</dt><dd>{SITUACAO_RECEITA[e.situacao_receita ?? ''] ?? '—'}</dd>
                <dt>Aberta em</dt><dd>{data(e.data_abertura) || '—'}</dd>
                {e.porte && <><dt>Porte</dt><dd>{e.porte}</dd></>}
                {sujeito && (
                  <><dt>Porte (taxas)</dt><dd>{e.porte_sanitario ? PORTE[e.porte_sanitario] : 'Mínimo (sem área, empregados ou capital informados)'}{e.porte_visa && ' · fixado pela VISA'}</dd></>
                )}
                <dt>Endereço</dt><dd>{endereco(e) || '—'}{e.complemento && `, ${e.complemento}`}</dd>
                {e.telefone && <><dt>Telefone</dt><dd>{e.telefone}</dd></>}
                {e.email && <><dt>E-mail</dt><dd>{e.email}</dd></>}
              </dl>
            </div>
          </section>

          <section className="bloco">
            <header>
              <div>
                <h2>Atividades e risco</h2>
                <p>O estabelecimento assume o maior risco entre suas atividades.</p>
              </div>
              <MarcaRisco risco={e.risco} />
            </header>
            <div className="corpo">
              <ul className="cnaes">
                {codigos.map((c, i) => (
                  <li key={c}>
                    <code>{cnae(c)}</code>
                    <span>
                      {cnaes?.find((x) => x.codigo === c)?.descricao ?? 'Atividade não encontrada na tabela'}
                      {i === 0 && <span className="mudo pequeno"> (principal)</span>}
                      {estadual(c) && <span className="mudo pequeno"> · competência estadual</span>}
                    </span>
                    <MarcaRisco risco={riscoDe(c)} rotulo={false} />
                  </li>
                ))}
              </ul>
              {pode.configurar(ctx.papel) && (
                <form action={marcarRisco} className="filtros" style={{ marginTop: 16, marginBottom: 0 }}>
                  <input type="hidden" name="id" value={e.id} />
                  <label htmlFor="risco" className="pequeno mudo">Classificação deste estabelecimento</label>
                  <select id="risco" name="risco" className="busca" style={{ flex: '0 1 220px' }}
                    defaultValue={e.risco_manual ? e.risco : 'automatico'}>
                    <option value="automatico">Automática pelo CNAE</option>
                    {(['alto', 'medio', 'baixo', 'nao_sujeito'] as Risco[]).map((r) => <option key={r} value={r}>{RISCO[r]}</option>)}
                  </select>
                  <button className="botao secundario">Salvar</button>
                </form>
              )}
            </div>
          </section>

          {municipal && (
            <section className="bloco">
              <header><div><h2>Porte e cobrança</h2><p>Área, empregados e capital definem o porte das taxas. A inscrição municipal liga ao SIA.</p></div></header>
              <div className="corpo form">
                <DadosFiscais e={e} acao={salvarDadosFiscais} coord={pode.configurar(ctx.papel)} />
                <ul className="lista">
                  {(lancamentos ?? []).map((l) => (
                    <li key={l.id} style={{ display: 'grid', gridTemplateColumns: '1fr auto', gap: 8, padding: '8px 0', alignItems: 'center' }}>
                      <span>
                        {l.exercicio} · {l.descricao}
                        <span className="mudo pequeno" style={{ display: 'block' }}>
                          {l.identificador} · {SITUACAO_LANCAMENTO[l.situacao]}
                          {l.pago_em && ` em ${data(l.pago_em)}`}{l.documento_arrecadacao && ` · DAM ${l.documento_arrecadacao}`}
                        </span>
                      </span>
                      <span style={{ textAlign: 'right' }}>
                        <b>{reais(Number(l.valor))}</b>
                        {pode.configurar(ctx.papel) && ['pendente', 'exportado'].includes(l.situacao) && (
                          <FormAcao acao={cancelarLancamento} ocultos={{ id: l.id }} abrir="Cancelar" perigo botao="Cancelar lançamento"
                            campos={[{ nome: 'motivo', rotulo: 'Motivo', tipo: 'area', obrigatorio: true }]} />
                        )}
                      </span>
                    </li>
                  ))}
                  {!lancamentos?.length && <li className="vazio" style={{ padding: '8px 0' }}>Nenhuma taxa lançada.</li>}
                </ul>
                {pode.configurar(ctx.papel) && !(lancamentos ?? []).some((l) => l.exercicio === ano && l.situacao !== 'cancelado') && (
                  <FormAcao acao={gerarLancamentos} secundario botao={`Lançar as taxas de ${ano}`}
                    ocultos={{ exercicio: String(ano), estabelecimento_id: e.id, origem: 'manual', situacoes: e.situacao }} />
                )}
              </div>
            </section>
          )}
        </div>

        <section className="bloco">
          <header><h2>Histórico</h2></header>
          <div className="corpo">
            {eventos.length ? (
              <ol className="linha-tempo">
                {eventos.map((ev, i) => (
                  <li key={i}>
                    <time dateTime={ev.quando}>{data(ev.quando)}</time>
                    {ev.href ? <Link href={ev.href}>{ev.texto}</Link> : ev.texto}
                  </li>
                ))}
              </ol>
            ) : (
              <p className="mudo">Nenhuma inspeção ou alvará registrado ainda.</p>
            )}
          </div>
        </section>
      </div>
    </>
  );
}

function DadosFiscais({ e, acao, coord }: {
  e: Estabelecimento; acao: typeof salvarDadosFiscais; coord: boolean;
}) {
  return (
    <details>
      <summary className="pequeno" style={{ cursor: 'pointer' }}>
        Inscrição municipal: <strong>{e.inscricao_municipal ?? 'não informada'}</strong> · Área: <strong>{e.area_m2 ? `${Number(e.area_m2).toLocaleString('pt-BR')} m²` : '—'}</strong>
        {' '}· Empregados: <strong>{e.empregados ?? '—'}</strong> (alterar)
      </summary>
      <div style={{ marginTop: 12 }}>
        <FormAcao acao={acao} ocultos={{ id: e.id }} botao="Salvar" secundario
          campos={[
            { nome: 'inscricao_municipal', rotulo: 'Inscrição municipal (cadastro mobiliário do SIA)', padrao: e.inscricao_municipal ?? '' },
            { nome: 'area_m2', rotulo: 'Área construída (m²)', tipo: 'numero', padrao: e.area_m2 != null ? String(e.area_m2).replace('.', ',') : '' },
            { nome: 'empregados', rotulo: 'Empregados', tipo: 'numero', padrao: e.empregados != null ? String(e.empregados) : '' },
            ...(coord ? [{ nome: 'porte_visa', rotulo: 'Porte fixado pela VISA', tipo: 'opcoes' as const, padrao: e.porte_visa ?? '',
              opcoes: [['', 'Calculado (área, empregados, capital)'], ['minimo', 'Mínimo'], ['pequeno', 'Pequeno'], ['medio', 'Médio'],
                ['grande', 'Grande'], ['excepcional', 'Excepcional']] as [string, string][] }] : []),
          ]} />
      </div>
    </details>
  );
}
