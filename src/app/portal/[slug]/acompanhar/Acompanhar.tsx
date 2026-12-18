'use client';

import Link from 'next/link';
import { useActionState } from 'react';
import { data, dataHora, cnpj, SITUACAO_PEDIDO, SITUACAO_DENUNCIA, CATEGORIA_DENUNCIA, TIPO_PEDIDO, RISCO } from '@/lib/formato';
import { ACCEPT } from '@/lib/arquivos';
import type { ResultadoAcompanhar } from '@/lib/portal';

type Acao = (estado: ResultadoAcompanhar, form: FormData) => Promise<ResultadoAcompanhar>;

export function Acompanhar({ slug, buscar, complementar }: { slug: string; buscar: Acao; complementar: Acao }) {
  const [busca, acaoBuscar, buscando] = useActionState(buscar, undefined);
  const [envio, acaoEnviar, enviando] = useActionState(complementar, undefined);
  const atual = envio?.dados ?? busca?.dados;
  const token = envio?.token ?? busca?.token ?? '';

  return (
    <div className="form">
      <form action={acaoBuscar} className="form bloco" style={{ padding: 20 }}>
        <div className="linha">
          <div className="campo">
            <label htmlFor="protocolo">Protocolo</label>
            <input id="protocolo" name="protocolo" placeholder="P-2026-00012" required autoCapitalize="characters"
              defaultValue={atual?.protocolo} />
          </div>
          <div className="campo">
            <label htmlFor="codigo">Código de acompanhamento</label>
            <input id="codigo" name="codigo" placeholder="ABCD-1234" required autoCapitalize="characters" autoComplete="off"
              defaultValue={token} />
          </div>
        </div>
        {busca?.erro && !atual && <p className="aviso erro" role="alert">{busca.erro}</p>}
        <div><button className="botao" disabled={buscando}>{buscando ? 'Buscando…' : 'Ver andamento'}</button></div>
      </form>

      {atual && (
        <>
          <section className="bloco">
            <header>
              <div>
                <h2>{atual.tipo === 'pedido' ? `Pedido ${atual.protocolo}` : `Denúncia ${atual.protocolo}`}</h2>
                <p>Recebido em {dataHora(atual.recebida_em)}</p>
              </div>
              <span className={`etiqueta ${atual.aberto ? 'info' : atual.situacao === 'deferida' || atual.situacao === 'procedente' ? 'ok' : ''}`}>
                {atual.tipo === 'pedido' ? SITUACAO_PEDIDO[atual.situacao] : SITUACAO_DENUNCIA[atual.situacao]}
              </span>
            </header>
            <div className="corpo form">
              {atual.tipo === 'pedido' ? (
                <dl className="dados">
                  <dt>Estabelecimento</dt><dd><strong>{atual.nome}</strong>{atual.cnpj && `, CNPJ ${cnpj(atual.cnpj)}`}</dd>
                  {atual.pedido && <><dt>Pedido</dt><dd>{TIPO_PEDIDO[atual.pedido]}</dd></>}
                  {atual.risco && <><dt>Risco</dt><dd>{RISCO[atual.risco]}</dd></>}
                  {atual.prazo && atual.aberto && <><dt>{atual.situacao === 'pendente' ? 'Responder até' : 'Prazo da análise'}</dt><dd>{data(atual.prazo)}</dd></>}
                </dl>
              ) : (
                <dl className="dados">
                  <dt>Assunto</dt><dd>{CATEGORIA_DENUNCIA[atual.categoria ?? 'outros']}</dd>
                </dl>
              )}

              {atual.exigencia && (
                <p className="aviso erro"><strong>A Vigilância Sanitária pediu:</strong> {atual.exigencia}</p>
              )}
              {atual.provisoria_ate && atual.codigo_verificacao && atual.aberto && atual.provisoria_ate >= new Date().toISOString().slice(0, 10) && (
                <p className="aviso ok">
                  Licença provisória válida até {data(atual.provisoria_ate)}.{' '}
                  <Link href={`/portal/${slug}/provisoria/${atual.codigo_verificacao}`} target="_blank">Abrir e imprimir</Link>
                </p>
              )}
              {atual.parecer && !atual.aberto && <p className="aviso info"><strong>Decisão:</strong> {atual.parecer}</p>}
              {atual.resposta && <p className="aviso info"><strong>Resposta da Vigilância Sanitária:</strong> {atual.resposta}</p>}

              <ol className="linha-tempo">
                {[...atual.andamentos].reverse().map((a, i) => (
                  <li key={i}><time dateTime={a.quando}>{dataHora(a.quando)}</time>{a.texto}</li>
                ))}
              </ol>

              {atual.anexos.length > 0 && (
                <div>
                  <h3 style={{ marginBottom: 6 }}>Arquivos enviados</h3>
                  <ul className="pequeno" style={{ margin: 0, paddingLeft: 18 }}>
                    {atual.anexos.map((a, i) => <li key={i}>{a.nome} <span className="mudo">({dataHora(a.enviado_em)})</span></li>)}
                  </ul>
                </div>
              )}
            </div>
          </section>

          {atual.aberto && (
            <form action={acaoEnviar} className="form bloco" style={{ padding: 20 }}>
              <h2>{atual.situacao === 'pendente' ? 'Responder à Vigilância Sanitária' : 'Enviar mensagem ou arquivos'}</h2>
              <input type="hidden" name="protocolo" value={atual.protocolo} />
              <input type="hidden" name="codigo" value={token} />
              <div className="campo">
                <label htmlFor="mensagem">Mensagem</label>
                <textarea id="mensagem" name="mensagem" rows={3} maxLength={2000} />
              </div>
              <div className="campo">
                <label htmlFor="arquivos">Arquivos (PDF ou foto, até 10 MB cada)</label>
                <input id="arquivos" type="file" name="doc:outros" accept={ACCEPT} multiple />
              </div>
              {envio?.erro && <p className="aviso erro" role="alert">{envio.erro}</p>}
              {envio?.ok && <p className="aviso ok" role="status">{envio.ok}</p>}
              <div><button className="botao" disabled={enviando}>{enviando ? 'Enviando…' : 'Enviar'}</button></div>
            </form>
          )}
        </>
      )}
    </div>
  );
}
