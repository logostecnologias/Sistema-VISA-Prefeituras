'use client';

import Link from 'next/link';
import { useMemo, useRef, useState } from 'react';
import { consultarCnpj, analisarAtividades } from '@/app/portal/acoes';
import { mascararCnpj } from '@/lib/cnpj';
import { cnae as fmtCnae, data as fmtData, RISCO, SITUACAO } from '@/lib/formato';
import { ACCEPT } from '@/lib/arquivos';
import { riscoFinal, type Analise, type ConsultaCnpj, type ResultadoPedido } from '@/lib/portal';
import { MarcaRisco } from './Selo';
import type { Situacao } from '@/lib/tipos';

type Props = {
  inicial?: string;
  slug: string;
  modo: 'portal' | 'equipe';
  provisoria: boolean;
  provisoriaDias: number;
  declaracao: string;
  enviar: (form: FormData) => Promise<ResultadoPedido>;
};

const ETAPAS = ['Empresa', 'Atividades', 'Documentos e envio'];

export function FormLicenca({ inicial='', slug, modo, provisoria, provisoriaDias, declaracao, enviar }: Props) {
  const form = useRef<HTMLFormElement>(null);
  const [etapa, setEtapa] = useState(0);
  const [cnpj, setCnpj] = useState(mascararCnpj(inicial));
  const [consulta, setConsulta] = useState<Extract<ConsultaCnpj, { cnpj: string }> | null>(null);
  const [principal, setPrincipal] = useState('');
  const [secundarios, setSecundarios] = useState('');
  const [analise, setAnalise] = useState<Extract<Analise, { atividades: unknown }> | null>(null);
  const [respostas, setRespostas] = useState<Record<number, boolean | undefined>>({});
  const [ocupado, setOcupado] = useState(false);
  const [erro, setErro] = useState('');
  const [resultado, setResultado] = useState<Extract<ResultadoPedido, { protocolo: string }> | null>(null);

  const cad = consulta?.cadastro ?? null;
  const tipo = cad?.tem_licenca ? 'renovacao' : 'inicial';
  const final = useMemo(() => (analise ? riscoFinal(analise.atividades, respostas) : null), [analise, respostas]);
  const perguntasPendentes = analise?.atividades.some((a) => a.perguntas.some((p) => respostas[p.numero] === undefined));
  const documentos = final && (final.risco === 'alto' || final.risco === 'medio') ? analise!.documentos[final.risco] : [];

  async function passo1() {
    setErro('');
    setOcupado(true);
    const r = await consultarCnpj(slug, cnpj);
    setOcupado(false);
    if ('erro' in r) return setErro(r.erro);
    setConsulta(r);
    setAnalise(null);
    if (r.cadastro) {
      setPrincipal(r.cadastro.cnaes[0] ?? '');
      setSecundarios(r.cadastro.cnaes.slice(1).join(', '));
    }
  }

  async function passo2() {
    setErro('');
    const f = form.current!;
    if (!cad) {
      for (const n of ['razao_social', 'logradouro', 'bairro']) {
        const el = f.elements.namedItem(n) as HTMLInputElement;
        if (!el.reportValidity()) return;
      }
    }
    const codigos = [principal, ...secundarios.split(/[^0-9/-]+/)].map((c) => c.replace(/\D/g, '')).filter(Boolean);
    if (!codigos[0] || codigos[0].length !== 7) return setErro('Informe a atividade principal: o CNAE tem 7 dígitos (ex.: 5611-2/01).');
    setOcupado(true);
    const r = await analisarAtividades(slug, codigos, tipo);
    setOcupado(false);
    if ('erro' in r) return setErro(r.erro);
    setAnalise(r);
    setRespostas({});
    setEtapa(1);
  }

  async function aoEnviar(ev: React.FormEvent<HTMLFormElement>) {
    ev.preventDefault();
    setErro('');
    setOcupado(true);
    try {
      const r = await enviar(new FormData(ev.currentTarget));
      if ('erro' in r) setErro(r.erro);
      else { setResultado(r); window.scrollTo({ top: 0 }); }
    } finally {
      setOcupado(false);
    }
  }

  if (resultado) return <Comprovante slug={slug} modo={modo} r={resultado} />;

  const situacaoCad = cad?.situacao as Situacao | undefined;

  return (
    <form ref={form} onSubmit={aoEnviar} className="form" noValidate={false}>
      <ol className="etapas">
        {ETAPAS.map((e, i) => (
          <li key={e} aria-current={i === etapa ? 'step' : undefined} className={i < etapa ? 'feita' : undefined}>{e}</li>
        ))}
      </ol>
      <input className="escondido" name="site" tabIndex={-1} autoComplete="off" aria-hidden="true" />
      <input type="hidden" name="tipo" value={tipo} />

      {/* 1. Empresa */}
      <section className="bloco" hidden={etapa !== 0}>
        <header><div><h2>Empresa</h2><p>Comece pelo CNPJ. Os dados do cadastro da Receita Federal aparecem sozinhos.</p></div></header>
        <div className="corpo form">
          <div className="campo" style={{ maxWidth: 320 }}>
            <label htmlFor="cnpj">CNPJ</label>
            <input id="cnpj" name="cnpj" inputMode="text" autoComplete="off" placeholder="00.000.000/0000-00" required
              value={cnpj} onChange={(e) => { setCnpj(mascararCnpj(e.target.value)); setConsulta(null); }} />
          </div>
          {!consulta && (
            <div><button type="button" className="botao" onClick={passo1} disabled={ocupado || cnpj.length < 18}>
              {ocupado ? 'Consultando…' : 'Continuar'}
            </button></div>
          )}

          {consulta?.pedido_aberto && (
            <p className="aviso info">
              Já existe um pedido em andamento para este CNPJ: protocolo <strong>{consulta.pedido_aberto}</strong>.{' '}
              {modo === 'portal'
                ? <>Acompanhe por ele em <Link href={`/portal/${slug}/acompanhar`}>Acompanhar protocolo</Link>.</>
                : 'Abra o pedido na lista de pedidos.'}
            </p>
          )}

          {consulta && !consulta.pedido_aberto && cad && (
            <>
              <dl className="dados">
                <dt>Razão social</dt><dd><strong>{cad.razao_social}</strong></dd>
                {cad.nome_fantasia && <><dt>Nome fantasia</dt><dd>{cad.nome_fantasia}</dd></>}
                <dt>Endereço</dt><dd>{[cad.logradouro, cad.numero, cad.complemento, cad.bairro].filter(Boolean).join(', ')}</dd>
                {situacaoCad && <><dt>Situação</dt><dd>{SITUACAO[situacaoCad]?.frase}{cad.valida_ate && ` (validade ${fmtData(cad.valida_ate)})`}</dd></>}
                <dt>Pedido</dt><dd>{tipo === 'renovacao' ? 'Renovação da licença sanitária' : 'Primeira licença sanitária'}</dd>
              </dl>
              <p className="pequeno mudo">
                Os dados vêm da Receita Federal. Se algo estiver desatualizado, atualize primeiro na Receita/Junta Comercial.
              </p>
              {(['razao_social', 'nome_fantasia', 'logradouro', 'numero', 'complemento', 'bairro', 'cep'] as const).map((k) => (
                <input key={k} type="hidden" name={k} value={cad[k] ?? ''} />
              ))}
            </>
          )}

          {consulta && !consulta.pedido_aberto && !cad && (
            <>
              <p className="aviso info">
                Este CNPJ ainda não está no cadastro de {modo === 'portal' ? 'empresas do município' : 'estabelecimentos'}.
                Preencha os dados como estão no cartão do CNPJ.
              </p>
              <div className="campo"><label htmlFor="razao_social">Razão social</label><input id="razao_social" name="razao_social" required maxLength={200} /></div>
              <div className="campo"><label htmlFor="nome_fantasia">Nome fantasia</label><input id="nome_fantasia" name="nome_fantasia" maxLength={200} /></div>
              <div className="linha">
                <div className="campo"><label htmlFor="logradouro">Endereço (rua, avenida)</label><input id="logradouro" name="logradouro" required maxLength={200} /></div>
                <div className="campo"><label htmlFor="numero">Número</label><input id="numero" name="numero" maxLength={20} /></div>
              </div>
              <div className="linha">
                <div className="campo"><label htmlFor="bairro">Bairro</label><input id="bairro" name="bairro" required maxLength={100} /></div>
                <div className="campo"><label htmlFor="complemento">Complemento</label><input id="complemento" name="complemento" maxLength={100} /></div>
              </div>
              <div className="campo" style={{ maxWidth: 200 }}><label htmlFor="cep">CEP</label><input id="cep" name="cep" inputMode="numeric" maxLength={10} /></div>
            </>
          )}

          {consulta && !consulta.pedido_aberto && (
            <>
              <div className={cad ? 'escondido' : 'linha'}>
                <div className="campo">
                  <label htmlFor="cnae_principal">Atividade principal (CNAE)</label>
                  <input id="cnae_principal" name="cnae_principal" placeholder="Ex.: 5611-2/01" value={principal}
                    onChange={(e) => setPrincipal(e.target.value)} readOnly={!!cad} />
                </div>
                <div className="campo">
                  <label htmlFor="cnaes_secundarios">Atividades secundárias (CNAE)</label>
                  <input id="cnaes_secundarios" name="cnaes_secundarios" placeholder="Separe por vírgula" value={secundarios}
                    onChange={(e) => setSecundarios(e.target.value)} readOnly={!!cad} />
                  <span className="ajuda">Estão no cartão do CNPJ.</span>
                </div>
              </div>
              <div><button type="button" className="botao" onClick={passo2} disabled={ocupado}>
                {ocupado ? 'Analisando as atividades…' : 'Continuar'}
              </button></div>
            </>
          )}
        </div>
      </section>

      {/* 2. Atividades e risco */}
      {analise && (
        <section className="bloco" hidden={etapa !== 1}>
          <header><div><h2>Atividades e risco sanitário</h2><p>Classificação pela Resolução CIB/MA nº 88/2020.</p></div></header>
          <div className="corpo form">
            <ul className="cnaes">
              {analise.atividades.map((a, i) => (
                <li key={a.codigo}>
                  <code>{fmtCnae(a.codigo)}</code>
                  <span>
                    {a.descricao}
                    {i === 0 && <span className="mudo pequeno"> (principal)</span>}
                    {a.risco !== 'nao_sujeito' && a.competencia === 'estado' && <span className="mudo pequeno"> · competência estadual</span>}
                  </span>
                  <MarcaRisco risco={a.risco === 'medio' && a.perguntas.some((p) => respostas[p.numero]) ? 'alto' : a.risco} rotulo={false} />
                </li>
              ))}
            </ul>

            {analise.atividades.some((a) => a.perguntas.length) && (
              <div className="form">
                <p>Responda para definir o risco das atividades marcadas pela Resolução (Anexo IV):</p>
                {analise.atividades.flatMap((a) => a.perguntas.map((p) => ({ ...p, cnae: a.codigo }))).filter(
                  (p, i, l) => l.findIndex((x) => x.numero === p.numero) === i,
                ).map((p) => (
                  <div className="pergunta" key={p.numero}>
                    <p>{p.pergunta}</p>
                    <div className="sim-nao" role="radiogroup">
                      {(['sim', 'nao'] as const).map((v) => (
                        <label key={v}>
                          <input type="radio" name={`resposta:${p.numero}`} value={v} required
                            onChange={() => setRespostas((r) => ({ ...r, [p.numero]: v === 'sim' }))} />
                          {v === 'sim' ? 'Sim' : 'Não'}
                        </label>
                      ))}
                    </div>
                  </div>
                ))}
              </div>
            )}

            {final && !perguntasPendentes && (
              final.estadual ? (
                <p className="aviso info">
                  A atividade principal é de <strong>competência estadual</strong>. A licença sanitária é emitida pela
                  SUVISA/SES-MA, pelo portal Empresa Fácil (empresafacil.ma.gov.br), e não pela prefeitura.
                </p>
              ) : final.risco === 'nao_sujeito' || final.risco === 'baixo' ? (
                <p className="aviso ok">
                  <strong>Dispensado de licença sanitária.</strong> As atividades informadas são de baixo risco ou não
                  sujeitas à vigilância sanitária (Lei nº 13.874/2019). O estabelecimento continua sujeito à fiscalização.
                </p>
              ) : (
                <p className="aviso info">
                  Risco do estabelecimento: <strong>{RISCO[final.risco].replace('Risco ', '')}</strong>.{' '}
                  {final.risco === 'medio' && provisoria
                    ? `Com a sua declaração, a licença provisória é emitida assim que o pedido for enviado, válida por até ${provisoriaDias} dias.`
                    : 'O alvará é emitido depois da análise dos documentos e da vistoria.'}
                </p>
              )
            )}

            <div className="acoes-linha">
              <button type="button" className="botao secundario" onClick={() => setEtapa(0)}>Voltar</button>
              <button type="button" className="botao" onClick={() => setEtapa(2)}
                disabled={!final || !!perguntasPendentes || final.estadual || final.risco === 'nao_sujeito' || final.risco === 'baixo'}>
                Continuar
              </button>
            </div>
          </div>
        </section>
      )}

      {/* 3. Dados, documentos e declaração */}
      {analise && final && (
        <div className="form" hidden={etapa !== 2}>
          <section className="bloco">
            <header><div><h2>Estabelecimento</h2><p>Usados para calcular as taxas pelo porte.</p></div></header>
            <div className="corpo form">
              <div className="linha">
                <div className="campo"><label htmlFor="area_m2">Área construída (m²)</label>
                  <input id="area_m2" name="area_m2" inputMode="decimal" defaultValue={cad?.area_m2 ?? ''} /></div>
                <div className="campo"><label htmlFor="empregados">Número de empregados</label>
                  <input id="empregados" name="empregados" inputMode="numeric" defaultValue={cad?.empregados ?? ''} /></div>
              </div>
              <div className="linha">
                <div className="campo"><label htmlFor="telefone">Telefone do estabelecimento</label><input id="telefone" name="telefone" maxLength={40} /></div>
                <div className="campo"><label htmlFor="email">E-mail do estabelecimento</label><input id="email" name="email" type="email" maxLength={120} /></div>
              </div>
            </div>
          </section>

          <section className="bloco">
            <header><div><h2>Quem faz o pedido</h2><p>A Vigilância Sanitária usa estes contatos para falar sobre o pedido.</p></div></header>
            <div className="corpo form">
              <div className="linha">
                <div className="campo"><label htmlFor="solicitante_nome">Nome completo</label><input id="solicitante_nome" name="solicitante_nome" required maxLength={150} /></div>
                <div className="campo"><label htmlFor="solicitante_cpf">CPF</label><input id="solicitante_cpf" name="solicitante_cpf" inputMode="numeric" maxLength={14} /></div>
              </div>
              <div className="linha">
                <div className="campo"><label htmlFor="solicitante_email">E-mail</label><input id="solicitante_email" name="solicitante_email" type="email" maxLength={120} /></div>
                <div className="campo"><label htmlFor="solicitante_telefone">Telefone ou WhatsApp</label><input id="solicitante_telefone" name="solicitante_telefone" maxLength={40} /></div>
              </div>
              {final.risco === 'alto' && (
                <>
                  <p className="pequeno mudo">Responsável técnico (quando a atividade exige):</p>
                  <div className="linha">
                    <div className="campo"><label htmlFor="rt_nome">Nome do responsável técnico</label><input id="rt_nome" name="rt_nome" maxLength={150} /></div>
                    <div className="linha" style={{ gap: 10 }}>
                      <div className="campo"><label htmlFor="rt_conselho">Conselho</label><input id="rt_conselho" name="rt_conselho" placeholder="CRF, CRN, CRO…" maxLength={40} /></div>
                      <div className="campo"><label htmlFor="rt_registro">Registro</label><input id="rt_registro" name="rt_registro" maxLength={40} /></div>
                    </div>
                  </div>
                </>
              )}
              {modo === 'equipe' && (
                <div className="linha">
                  <div className="campo">
                    <label htmlFor="origem">Recebido por</label>
                    <select id="origem" name="origem" defaultValue="balcao">
                      <option value="balcao">Balcão de atendimento</option>
                      <option value="redesim">Empresa Fácil/REDESIM</option>
                    </select>
                  </div>
                  <div className="campo">
                    <label htmlFor="protocolo_externo">Nº do processo no Empresa Fácil</label>
                    <input id="protocolo_externo" name="protocolo_externo" maxLength={60} placeholder="Se veio pela REDESIM" />
                  </div>
                </div>
              )}
            </div>
          </section>

          <section className="bloco">
            <header><div><h2>Documentos</h2><p>PDF ou foto legível, até 10 MB cada. <span className="obrig">*</span> obrigatório.</p></div></header>
            <div className="corpo">
              {documentos.map((d) => (
                <div className="doc-linha" key={d.codigo}>
                  <label htmlFor={`doc-${d.codigo}`}>
                    {d.descricao}{d.obrigatorio && <span className="obrig"> *</span>}
                    {d.ajuda && <span className="ajuda">{d.ajuda}</span>}
                  </label>
                  <input id={`doc-${d.codigo}`} type="file" name={`doc:${d.codigo}`} accept={ACCEPT} multiple
                    required={d.obrigatorio && modo === 'portal'} />
                </div>
              ))}
              {modo === 'portal' && (
                <p className="pequeno mudo" style={{ marginTop: 10 }}>
                  Se faltar algum documento agora, envie depois pela página Acompanhar protocolo.
                </p>
              )}
            </div>
          </section>

          <label className="declaracao">
            <input type="checkbox" name="autodeclaracao" value="sim" required={modo === 'portal'} />
            <span>
              {modo === 'equipe' && <strong>O requerente assinou a declaração abaixo. </strong>}
              {declaracao}
            </span>
          </label>

          {erro && <p className="aviso erro" role="alert">{erro}</p>}
          <div className="acoes-linha">
            <button type="button" className="botao secundario" onClick={() => setEtapa(1)}>Voltar</button>
            <button className="botao" disabled={ocupado}>{ocupado ? 'Enviando…' : modo === 'portal' ? 'Enviar pedido' : 'Registrar pedido'}</button>
          </div>
        </div>
      )}

      {erro && etapa !== 2 && <p className="aviso erro" role="alert">{erro}</p>}
    </form>
  );
}

function Comprovante({ slug, modo, r }: { slug: string; modo: 'portal' | 'equipe'; r: Extract<ResultadoPedido, { protocolo: string }> }) {
  return (
    <div className="comprovante" role="status">
      <h2 style={{ fontSize: 'var(--fs-4)' }}>{modo === 'portal' ? 'Pedido enviado' : 'Pedido registrado'}</h2>
      <div className="codigos">
        <div><span>Protocolo</span><b>{r.protocolo}</b></div>
        <div><span>Código de acompanhamento</span><b>{r.token}</b></div>
      </div>
      <p>
        <strong>Guarde os dois códigos.</strong> Com eles {modo === 'portal' ? 'você acompanha' : 'o requerente acompanha'} o pedido
        e envia documentos em <Link href={`/portal/${slug}/acompanhar`}>Acompanhar protocolo</Link>. O código de acompanhamento
        não aparece de novo.
      </p>
      {r.provisoria_ate && r.codigo_verificacao && (
        <p className="aviso ok">
          <strong>Licença provisória concedida</strong>, válida até {fmtData(r.provisoria_ate)} ou até a decisão final do
          pedido. <Link href={`/portal/${slug}/provisoria/${r.codigo_verificacao}`} target="_blank">Abrir e imprimir a licença provisória</Link>.
        </p>
      )}
      {r.aviso && <p className="aviso erro">{r.aviso}</p>}
      <div className="acoes-linha">
        <button type="button" className="botao secundario" onClick={() => window.print()}>Imprimir comprovante</button>
        {modo === 'equipe' && r.id && <Link className="botao" href={`/pedidos/${r.id}`}>Abrir o pedido</Link>}
      </div>
    </div>
  );
}
