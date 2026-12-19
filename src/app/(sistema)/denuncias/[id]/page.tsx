import Link from 'next/link';
import { notFound } from 'next/navigation';
import { contexto, pode } from '@/lib/contexto';
import { supabaseServidor } from '@/lib/supabase';
import { data, dataHora, nomeDe, endereco, cnpj, SITUACAO_DENUNCIA, CATEGORIA_DENUNCIA, ORIGEM_DENUNCIA } from '@/lib/formato';
import { FormAcao } from '@/components/FormAcao';
import { tramitarDenuncia } from '@/app/acoes-gestao';

export const metadata = { title: 'Denúncia' };

export default async function Denuncia({
  params, searchParams,
}: { params: Promise<{ id: string }>; searchParams: Promise<{ novo?: string; buscar?: string; registrado?: string }> }) {
  const { id } = await params;
  const { novo, buscar, registrado } = await searchParams;
  const ctx = await contexto();
  const sb = await supabaseServidor();
  const { data: d } = await sb.from('denuncias').select('*').eq('id', id).eq('municipio_id', ctx.municipio.id).maybeSingle();
  if (!d) notFound();

  const termo = (buscar ?? '').replace(/[%,()]/g, ' ').trim();
  const [{ data: anexos }, { data: andamentos }, { data: equipe }, { data: est }, { data: achados }] = await Promise.all([
    sb.from('anexos').select('id, nome, caminho, enviado_em').eq('denuncia_id', id).order('enviado_em'),
    sb.from('andamentos').select('quando, texto, publico, autor_id').eq('denuncia_id', id).order('quando', { ascending: false }),
    sb.from('membros').select('user_id, nome, papel').eq('municipio_id', d.municipio_id).eq('ativo', true).order('nome'),
    d.estabelecimento_id
      ? sb.from('v_estabelecimentos').select('id, nome_fantasia, razao_social, cnpj, logradouro, numero, bairro, situacao').eq('id', d.estabelecimento_id).eq('municipio_id', ctx.municipio.id).maybeSingle()
      : Promise.resolve({ data: null }),
    termo.length >= 3
      ? sb.from('estabelecimentos').select('id, nome_fantasia, razao_social, cnpj, logradouro, numero, bairro')
          .eq('municipio_id', d.municipio_id)
          .or(`nome_fantasia.ilike.%${termo}%,razao_social.ilike.%${termo}%,cnpj.ilike.%${termo.replace(/\W/g, '')}%`).limit(8)
      : Promise.resolve({ data: null }),
  ]);
  const links = new Map<string, string>();
  if (anexos?.length) {
    const { data: assinados } = await sb.storage.from('documentos').createSignedUrls(anexos.map((a) => a.caminho), 3600);
    for (const a of assinados ?? []) if (a.path && a.signedUrl) links.set(a.path, a.signedUrl);
  }
  const nomeMembro = (uid: string | null) => (uid ? equipe?.find((m) => m.user_id === uid)?.nome ?? 'Equipe' : null);
  const aberta = ['aberta', 'apurando'].includes(d.situacao);
  const trata = pode.fiscalizar(ctx.papel);

  return (
    <>
      <p className="pequeno" style={{ marginBottom: 14 }}><Link href="/denuncias">Denúncias</Link></p>
      {registrado && <p className="aviso ok" role="status" style={{ marginBottom: 20 }}>Inspeção registrada e ligada à denúncia.</p>}
      {novo && (
        <div className="comprovante" style={{ marginBottom: 22 }}>
          <strong>Denúncia registrada. Passe os códigos ao denunciante, se ele quiser acompanhar pelo portal:</strong>
          <div className="codigos">
            <div><span>Protocolo</span><b>{d.protocolo}</b></div>
            <div><span>Código de acompanhamento</span><b>{novo}</b></div>
          </div>
        </div>
      )}

      <div className="cabeca">
        <div>
          <h1>Denúncia {d.protocolo}</h1>
          <p className="apoio">
            {CATEGORIA_DENUNCIA[d.categoria]} · {ORIGEM_DENUNCIA[d.origem]} · recebida em {dataHora(d.recebida_em)}
            {aberta && d.prazo && ` · apurar até ${data(d.prazo)}`}
          </p>
        </div>
        <span className={`etiqueta ${d.situacao === 'procedente' ? 'ok' : aberta ? 'info' : ''}`} style={{ fontSize: 'var(--fs-2)', padding: '6px 14px' }}>
          {SITUACAO_DENUNCIA[d.situacao]}
        </span>
      </div>

      {aberta && trata && (
        <div className="acoes-linha" style={{ marginBottom: 22 }}>
          {d.estabelecimento_id && (
            <Link className="botao" href={`/estabelecimentos/${d.estabelecimento_id}/inspecao?denuncia=${id}`}>Registrar inspeção</Link>
          )}
          <FormAcao acao={tramitarDenuncia} ocultos={{ id, acao: 'atribuir' }} abrir="Encaminhar a um fiscal" botao="Encaminhar"
            campos={[{ nome: 'responsavel', rotulo: 'Fiscal responsável', tipo: 'opcoes', obrigatorio: true,
              opcoes: (equipe ?? []).filter((m) => m.papel !== 'atendimento').map((m) => [m.user_id, m.nome] as [string, string]) }]} />
          <FormAcao acao={tramitarDenuncia} ocultos={{ id, acao: 'prazo' }} abrir="Mudar prazo" botao="Salvar prazo"
            campos={[{ nome: 'prazo', rotulo: 'Apurar até', tipo: 'data', obrigatorio: true, padrao: d.prazo ?? undefined }]} />
          <FormAcao acao={tramitarDenuncia} ocultos={{ id, acao: 'concluir' }} abrir="Concluir" botao="Concluir a denúncia"
            campos={[
              { nome: 'situacao', rotulo: 'Conclusão', tipo: 'opcoes', obrigatorio: true,
                opcoes: [['procedente', 'Procedente (irregularidade confirmada)'], ['improcedente', 'Improcedente (não confirmada)'], ['arquivada', 'Arquivada (sem como apurar)']] },
              { nome: 'texto', rotulo: 'Resposta ao denunciante (aparece no portal)', tipo: 'area', obrigatorio: true },
            ]} />
        </div>
      )}

      <div className="grade-2">
        <div style={{ display: 'grid', gap: 20 }}>
          <section className="bloco">
            <header><h2>Relato</h2></header>
            <div className="corpo form">
              <p style={{ whiteSpace: 'pre-wrap' }}>{d.descricao}</p>
              <dl className="dados">
                <dt>Estabelecimento informado</dt><dd>{d.estabelecimento_informado ?? '—'}</dd>
                <dt>Local</dt><dd>{[d.local_informado, d.bairro].filter(Boolean).join(' — ') || '—'}</dd>
                <dt>Denunciante</dt><dd>{d.anonima ? 'Anônimo' : `${d.denunciante_nome ?? ''} · ${d.denunciante_contato ?? ''}`}</dd>
                {d.resposta && <><dt>Resposta</dt><dd>{d.resposta}</dd></>}
              </dl>
              {anexos && anexos.length > 0 && (
                <div style={{ display: 'flex', gap: 10, flexWrap: 'wrap' }}>
                  {anexos.map((a) => links.get(a.caminho) && (
                    <a key={a.id} href={links.get(a.caminho)} target="_blank" rel="noreferrer">
                      {/* eslint-disable-next-line @next/next/no-img-element */}
                      <img src={links.get(a.caminho)} alt={a.nome} style={{ width: 120, height: 120, objectFit: 'cover', borderRadius: 6, border: '1px solid var(--linha)' }} />
                    </a>
                  ))}
                </div>
              )}
            </div>
          </section>

          <section className="bloco">
            <header><h2>Estabelecimento</h2></header>
            <div className="corpo form">
              {est ? (
                <p>
                  <Link href={`/estabelecimentos/${est.id}`}><strong>{nomeDe(est)}</strong></Link><br />
                  <span className="mudo pequeno">{cnpj(est.cnpj)} · {endereco(est)}</span>
                </p>
              ) : (
                <p className="mudo">Ainda não ligada ao cadastro. Ligue para a denúncia pesar na fila de fiscalização.</p>
              )}
              {aberta && (
                <>
                  <form className="filtros" style={{ marginBottom: 0 }}>
                    <input name="buscar" defaultValue={buscar} className="busca" placeholder="Buscar estabelecimento por nome ou CNPJ" />
                    <button className="botao secundario">Buscar</button>
                  </form>
                  {achados && (
                    <ul className="lista">
                      {achados.map((a) => (
                        <li key={a.id} style={{ display: 'flex', justifyContent: 'space-between', gap: 10, padding: '8px 0', alignItems: 'center' }}>
                          <span>{nomeDe(a)}<span className="sec pequeno mudo" style={{ display: 'block' }}>{cnpj(a.cnpj)} · {endereco(a)}</span></span>
                          <FormAcao acao={tramitarDenuncia} ocultos={{ id, acao: 'vincular', estabelecimento: a.id }} botao="Ligar" secundario />
                        </li>
                      ))}
                      {!achados.length && <li className="vazio">Nada encontrado.</li>}
                    </ul>
                  )}
                </>
              )}
            </div>
          </section>
        </div>

        <section className="bloco">
          <header><h2>Andamento</h2></header>
          <div className="corpo">
            <ol className="linha-tempo">
              {(andamentos ?? []).map((a, i) => (
                <li key={i}>
                  <time dateTime={a.quando}>{dataHora(a.quando)}{nomeMembro(a.autor_id) && ` · ${nomeMembro(a.autor_id)}`}{!a.publico && ' · interno'}</time>
                  {a.texto}
                </li>
              ))}
            </ol>
            <FormAcao acao={tramitarDenuncia} ocultos={{ id, acao: 'nota' }} abrir="Anotação interna" botao="Salvar anotação"
              campos={[{ nome: 'texto', rotulo: 'Anotação (o denunciante não vê)', tipo: 'area', obrigatorio: true }]} />
          </div>
        </section>
      </div>
    </>
  );
}
