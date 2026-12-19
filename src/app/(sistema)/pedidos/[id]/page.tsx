import { fluxoPedido } from '@/lib/fluxo';
import { TaxasPedido } from '@/components/TaxasPedido';
import { reais } from '@/lib/formato';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { contexto, pode } from '@/lib/contexto';
import { supabaseServidor } from '@/lib/supabase';
import {
  cnpj, cnae, data, dataHora, SITUACAO_PEDIDO, TIPO_PEDIDO, ORIGEM_PEDIDO, RISCO,
} from '@/lib/formato';
import { MarcaRisco } from '@/components/Selo';
import { FormAcao } from '@/components/FormAcao';
import { tramitarPedido, anexarAoPedido } from '@/app/acoes-gestao';
import { ACCEPT } from '@/lib/arquivos';
import type { Risco } from '@/lib/tipos';

export const metadata = { title: 'Pedido de licença' };

const ABERTOS = ['recebida', 'em_analise', 'pendente', 'vistoria'];

export default async function Pedido({
  params, searchParams,
}: { params: Promise<{ id: string }>; searchParams: Promise<{ registrado?: string }> }) {
  const { id } = await params;
  const { registrado } = await searchParams;
  const ctx = await contexto();
  const sb = await supabaseServidor();
  const { data: s } = await sb.from('solicitacoes').select('*').eq('id', id).eq('municipio_id', ctx.municipio.id).maybeSingle();
  if (!s) notFound();
  const codigos = [s.cnae_principal, ...(s.cnaes_secundarios ?? [])];

  const [{ data: atv }, { data: docs }, { data: anexos }, { data: andamentos }, { data: equipe }, { data: perguntas }] =
    await Promise.all([
      sb.rpc('analisar_atividades', { p_municipio: s.municipio_id, p_cnaes: codigos }),
      sb.rpc('documentos_requeridos', { p_municipio: s.municipio_id, p_cnaes: codigos, p_risco: s.risco, p_tipo: s.tipo }),
      sb.from('anexos').select('id, tipo, nome, caminho, tamanho, enviado_em, enviado_por').eq('solicitacao_id', id).order('enviado_em'),
      sb.from('andamentos').select('quando, texto, publico, autor_id').eq('solicitacao_id', id).order('quando', { ascending: false }),
      sb.from('membros').select('user_id, nome').eq('municipio_id', s.municipio_id),
      sb.from('cnae_perguntas').select('numero, pergunta'),
    ]);

  const links = new Map<string, string>();
  if (anexos?.length) {
    const { data: assinados } = await sb.storage.from('documentos').createSignedUrls(anexos.map((a) => a.caminho), 3600);
    for (const a of assinados ?? []) if (a.path && a.signedUrl) links.set(a.path, a.signedUrl);
  }
  const nomeDe = (uid: string | null) => (uid ? equipe?.find((m) => m.user_id === uid)?.nome ?? 'Equipe' : null);
  const aberto = ABERTOS.includes(s.situacao);
  const hoje = new Date().toISOString().slice(0, 10);
  const provVigente = s.provisoria_ate && s.provisoria_ate >= hoje && aberto;
  const coord = pode.emitirAlvara(ctx.papel);
  const respondidas = Object.entries((s.respostas ?? {}) as Record<string, boolean>);
  const tipoDocs = new Map((docs ?? []).map((d: { codigo: string; descricao: string }) => [d.codigo, d.descricao]));

  const [itens, cobrancas, visita] = await Promise.all([
    sb.from('taxas').select('id,codigo,descricao,base_legal,valor,cnaes,modalidade_pedido')
      .eq('municipio_id',ctx.municipio.id).eq('ativa',true).not('modalidade_pedido','is',null).order('codigo'),
    sb.from('lancamentos').select('id,taxa_id,descricao,valor,situacao,modalidade_pedido,identificador')
      .eq('municipio_id',ctx.municipio.id).eq('solicitacao_id',id).neq('situacao','cancelado'),
    sb.from('inspecoes').select('resultado').eq('municipio_id',ctx.municipio.id).eq('solicitacao_id',id)
      .order('realizada_em',{ascending:false}).order('criado_em',{ascending:false}).limit(1).maybeSingle(),
  ]);
  const faltam = (docs ?? []).filter((d:{obrigatorio:boolean;codigo:string}) => d.obrigatorio && !anexos?.some(a=>a.tipo===d.codigo)).length;
  const lancadas = cobrancas.data ?? [];
  const saldo = lancadas.some(l=>l.situacao!=='pago');
  const [etapa, orientacao] = fluxoPedido(s.situacao, faltam, visita.data?.resultado, saldo);
  const disponiveis = (itens.data ?? []).filter(t=>!lancadas.some(l=>l.taxa_id===t.id ||
    (t.modalidade_pedido!=='fiscalizacao' && l.modalidade_pedido===t.modalidade_pedido)));
  const etapas = ['Entrada','Documentos','Taxas','Vistoria','Decisão','Conclusão'];

  return (
    <>
      <p className="pequeno" style={{ marginBottom: 14 }}><Link href="/pedidos">Pedidos de licença</Link></p>
      {registrado && <p className="aviso ok" role="status" style={{ marginBottom: 20 }}>Vistoria registrada.</p>}

      <div className="cabeca">
        <div>
          <h1>{s.nome_fantasia || s.razao_social}</h1>
          <p className="apoio">
            Pedido {s.protocolo} · {TIPO_PEDIDO[s.tipo]} · {ORIGEM_PEDIDO[s.origem]}
            {s.protocolo_externo && ` (processo ${s.protocolo_externo})`} · recebido em {dataHora(s.recebida_em)}
          </p>
        </div>
        <span className={`etiqueta ${s.situacao === 'deferida' ? 'ok' : s.situacao === 'indeferida' ? 'perigo' : s.situacao === 'pendente' ? 'atencao' : 'info'}`}
          style={{ fontSize: 'var(--fs-2)', padding: '6px 14px' }}>
          {SITUACAO_PEDIDO[s.situacao]}
        </span>
      </div>

      <section className="bloco" style={{padding:18,marginBottom:18}}>
        <h2>Próxima ação</h2>
        <ol style={{display:'flex',flexWrap:'wrap',gap:8,listStyle:'none',padding:0,marginBlock:14}}>
          {etapas.map((nome,i)=><li key={nome} className={'etiqueta '+(i===etapa?'info':'')} aria-current={i===etapa?'step':undefined}>
            {i+1} · {nome}</li>)}
        </ol>
        <p>{orientacao}</p>
        {aberto && faltam>0 && <p className="aviso erro">Documentos obrigatórios sem anexo correspondente: {faltam}</p>}
        <div className="acoes-linha" style={{marginTop:12}}>
          {s.estabelecimento_id && <Link href={'/estabelecimentos/'+s.estabelecimento_id}>Ficha, autos e histórico</Link>}
          {s.licenca_id && <Link href={'/alvara/'+s.licenca_id}>Abrir alvará</Link>}
          {coord && <Link href="/cobranca">Cobrança e pagamentos</Link>}
        </div>
      </section>
      <details className="bloco" style={{padding:18,marginBottom:18}} open={saldo}>
        <summary style={{cursor:'pointer'}}><strong>Taxas do pedido · {reais(lancadas.reduce((a,l)=>a+Math.round(l.valor*100),0)/100)}</strong></summary>
        {lancadas.map(l=><p key={l.id}>{l.descricao} · {reais(l.valor)} · {l.situacao} <small>{l.identificador}</small></p>)}
        {itens.error || cobrancas.error ? <p role="alert">Consulta financeira indisponível. Verifique a atualização do banco.</p> :
          coord && ['em_analise','vistoria'].includes(s.situacao) ?
          <TaxasPedido atividades={codigos} key={lancadas.map(l=>l.id).join()} municipio={ctx.municipio.id} pedido={id} inicial={s.tipo==='inicial'} tarifas={disponiveis}/> :
          <p className="pequeno">A coordenação pode lançar taxas durante a análise ou vistoria.</p>}
        {coord && <Link href="/taxas">Conferir tabela municipal</Link>}
      </details>

      {provVigente && (
        <p className="aviso info" style={{ marginBottom: 16 }}>
          Licença provisória vigente até {data(s.provisoria_ate)} (autodeclaração de médio risco).{' '}
          <Link href={`/portal/${ctx.municipio.slug}/provisoria/${s.codigo_verificacao}`} target="_blank">Ver documento</Link>
        </p>
      )}
      {s.situacao === 'pendente' && s.exigencia && (
        <p className="aviso erro" style={{ marginBottom: 16 }}>
          Aguardando o requerente{s.prazo && ` até ${data(s.prazo)}`}: {s.exigencia}
        </p>
      )}
      {s.parecer && !aberto && <p className="aviso info" style={{ marginBottom: 16 }}><strong>Decisão:</strong> {s.parecer}</p>}

      {aberto && (
        <div className="acoes-linha" style={{ marginBottom: 22 }}>
          {s.situacao === 'recebida' && (
            <FormAcao acao={tramitarPedido} ocultos={{ id, acao: 'assumir' }} botao="Assumir a análise" />
          )}
          {s.estabelecimento_id && pode.fiscalizar(ctx.papel) && (
            <Link className="botao secundario" href={`/estabelecimentos/${s.estabelecimento_id}/inspecao?pedido=${id}`}>Registrar vistoria</Link>
          )}
          {s.estabelecimento_id && coord && (etapa===4 || (etapa===2 && !faltam && (!visita.data || visita.data.resultado==='satisfatorio'))) && !visita.error && !cobrancas.error && docs && anexos && (
            <Link className="botao" href={`/estabelecimentos/${s.estabelecimento_id}/alvara?pedido=${id}`}>Deferir e emitir alvará</Link>
          )}
          <FormAcao acao={tramitarPedido} ocultos={{ id, acao: 'exigir' }} abrir="Pedir complementação" botao="Enviar ao requerente"
            campos={[
              { nome: 'texto', rotulo: 'O que o requerente precisa enviar ou corrigir', tipo: 'area', obrigatorio: true },
              { nome: 'prazo', rotulo: 'Prazo para responder', tipo: 'data' },
            ]} />
          {s.situacao !== 'vistoria' && (
            <FormAcao acao={tramitarPedido} ocultos={{ id, acao: 'vistoria' }} abrir="Encaminhar para vistoria" botao="Encaminhar"
              campos={[{ nome: 'prazo', rotulo: 'Vistoria prevista até', tipo: 'data' }]} />
          )}
          {coord && (
            <FormAcao acao={tramitarPedido} ocultos={{ id, acao: 'indeferir' }} abrir="Indeferir" perigo botao="Confirmar indeferimento"
              campos={[{ nome: 'texto', rotulo: 'Motivo (o requerente vê)', tipo: 'area', obrigatorio: true }]} />
          )}
          {coord && provVigente && (
            <FormAcao acao={tramitarPedido} ocultos={{ id, acao: 'revogar_provisoria' }} abrir="Revogar provisória" perigo botao="Revogar"
              campos={[{ nome: 'texto', rotulo: 'Motivo (o requerente vê)', tipo: 'area', obrigatorio: true }]} />
          )}
          {coord && (
            <FormAcao acao={tramitarPedido} ocultos={{ id, acao: 'cancelar' }} abrir="Cancelar" perigo botao="Cancelar o pedido"
              campos={[{ nome: 'texto', rotulo: 'Motivo (o requerente vê)', tipo: 'area', obrigatorio: true }]} />
          )}
        </div>
      )}

      <div className="grade-2">
        <div style={{ display: 'grid', gap: 20 }}>
          <section className="bloco">
            <header>
              <h2>Estabelecimento</h2>
              {s.estabelecimento_id && <Link className="pequeno" href={`/estabelecimentos/${s.estabelecimento_id}`}>Abrir ficha</Link>}
            </header>
            <div className="corpo">
              <dl className="dados">
                <dt>Razão social</dt><dd>{s.razao_social}</dd>
                <dt>CNPJ</dt><dd>{cnpj(s.cnpj)}</dd>
                <dt>Endereço</dt><dd>{[s.logradouro, s.numero, s.complemento, s.bairro].filter(Boolean).join(', ') || '—'}</dd>
                <dt>Área</dt><dd>{s.area_m2 ? `${Number(s.area_m2).toLocaleString('pt-BR')} m²` : '—'}</dd>
                <dt>Empregados</dt><dd>{s.empregados ?? '—'}</dd>
                {(s.telefone || s.email) && <><dt>Contato</dt><dd>{[s.telefone, s.email].filter(Boolean).join(' · ')}</dd></>}
              </dl>
            </div>
          </section>

          <section className="bloco">
            <header><h2>Atividades</h2><MarcaRisco risco={s.risco as Risco} /></header>
            <div className="corpo">
              <ul className="cnaes">
                {((atv ?? []) as { codigo: string; descricao: string; risco: Risco }[]).map((a, i) => (
                  <li key={a.codigo}>
                    <code>{cnae(a.codigo)}</code>
                    <span>{a.descricao}{i === 0 && <span className="mudo pequeno"> (principal)</span>}</span>
                    <MarcaRisco risco={a.risco} rotulo={false} />
                  </li>
                ))}
              </ul>
              {respondidas.length > 0 && (
                <div style={{ marginTop: 14 }}>
                  <h3 style={{ marginBottom: 6 }}>Respostas do Anexo IV</h3>
                  <ul className="pequeno" style={{ margin: 0, paddingLeft: 18 }}>
                    {respondidas.map(([n, v]) => (
                      <li key={n}>{perguntas?.find((p) => String(p.numero) === n)?.pergunta ?? `Pergunta ${n}`}{' '}
                        <strong>{v ? 'Sim' : 'Não'}</strong></li>
                    ))}
                  </ul>
                  <p className="pequeno mudo" style={{ marginTop: 6 }}>Resposta &quot;sim&quot; torna a atividade de alto risco. Risco do pedido: {RISCO[s.risco as Risco]}.</p>
                </div>
              )}
            </div>
          </section>

          <section className="bloco">
            <header><h2>Requerente</h2></header>
            <div className="corpo">
              <dl className="dados">
                <dt>Nome</dt><dd>{s.solicitante_nome}</dd>
                {s.solicitante_cpf && <><dt>CPF</dt><dd>{s.solicitante_cpf.replace(/(\d{3})(\d{3})(\d{3})(\d{2})/, '$1.$2.$3-$4')}</dd></>}
                <dt>Contato</dt><dd>{[s.solicitante_telefone, s.solicitante_email].filter(Boolean).join(' · ') || '—'}</dd>
                {s.rt_nome && <><dt>Responsável técnico</dt><dd>{s.rt_nome}{s.rt_conselho && ` · ${s.rt_conselho} ${s.rt_registro ?? ''}`}</dd></>}
                <dt>Autodeclaração</dt><dd>{s.autodeclaracao ? `Aceita em ${dataHora(s.declarada_em)}` : 'Não'}</dd>
              </dl>
              {s.declaracao_texto && <p className="pequeno mudo" style={{ marginTop: 10 }}>{s.declaracao_texto}</p>}
            </div>
          </section>
        </div>

        <div style={{ display: 'grid', gap: 20 }}>
          <section className="bloco">
            <header><h2>Documentos</h2><p>{anexos?.length ?? 0} arquivo(s)</p></header>
            <div className="corpo">
              <ul className="lista">
                {(docs ?? []).map((d: { codigo: string; descricao: string; obrigatorio: boolean }) => {
                  const recebidos = (anexos ?? []).filter((a) => a.tipo === d.codigo);
                  return (
                    <li key={d.codigo} style={{ padding: '8px 0' }}>
                      <span className={`etiqueta ${recebidos.length ? 'ok' : d.obrigatorio ? 'perigo' : ''}`} style={{ marginRight: 8 }}>
                        {recebidos.length ? 'Recebido' : d.obrigatorio ? 'Falta' : 'Opcional'}
                      </span>
                      {d.descricao}
                      {recebidos.map((a) => (
                        <span key={a.id} className="sec pequeno" style={{ display: 'block', marginLeft: 4 }}>
                          {links.get(a.caminho) ? <a href={links.get(a.caminho)} target="_blank" rel="noreferrer">{a.nome}</a> : a.nome}
                          {' '}<span className="mudo">({dataHora(a.enviado_em)})</span>
                        </span>
                      ))}
                    </li>
                  );
                })}
                {(anexos ?? []).filter((a) => !tipoDocs.has(a.tipo)).map((a) => (
                  <li key={a.id} style={{ padding: '8px 0' }}>
                    {links.get(a.caminho) ? <a href={links.get(a.caminho)} target="_blank" rel="noreferrer">{a.nome}</a> : a.nome}
                    {' '}<span className="mudo pequeno">({dataHora(a.enviado_em)})</span>
                  </li>
                ))}
              </ul>
              {aberto && (
                <div style={{ marginTop: 12 }}>
                  <FormAcao acao={anexarAoPedido} ocultos={{ id }} abrir="Anexar documento recebido" botao="Anexar"
                    campos={[
                      { nome: 'tipo', rotulo: 'Documento', tipo: 'opcoes', padrao: 'outros',
                        opcoes: [...(docs ?? []).map((d: { codigo: string; descricao: string }) => [d.codigo, d.descricao] as [string, string]), ['outros', 'Outro']] },
                      { nome: 'doc:arquivo', rotulo: 'Arquivo', tipo: 'arquivo', obrigatorio: true, accept: ACCEPT },
                    ]} />
                </div>
              )}
            </div>
          </section>

          <section className="bloco">
            <header><h2>Andamento</h2></header>
            <div className="corpo">
              <ol className="linha-tempo">
                {(andamentos ?? []).map((a, i) => (
                  <li key={i}>
                    <time dateTime={a.quando}>
                      {dataHora(a.quando)}{nomeDe(a.autor_id) && ` · ${nomeDe(a.autor_id)}`}{!a.publico && ' · interno'}
                    </time>
                    {a.texto}
                  </li>
                ))}
              </ol>
              <FormAcao acao={tramitarPedido} ocultos={{ id, acao: 'nota' }} abrir="Anotação interna" botao="Salvar anotação"
                campos={[{ nome: 'texto', rotulo: 'Anotação (o requerente não vê)', tipo: 'area', obrigatorio: true }]} />
            </div>
          </section>
        </div>
      </div>
    </>
  );
}
