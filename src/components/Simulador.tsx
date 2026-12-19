'use client';
import { useState, useMemo } from 'react';
import { reais, cnae } from '@/lib/formato';
import {
  versao,
  grupos,
  perfis,
  sugerir,
  tabela,
  itens,
  calcular,
  impedimento,
  projetar,
  type Empresa,
  type Linha,
  type Fase,
} from '@/lib/simulacao';
import { Exportar } from './Exportar';

const moeda = (n: number) => reais(n / 100);
const normal = (s: string) =>
  s
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase();
const total = (v: number | null) => (v === null ? '—' : moeda(v));
const padrao = '4721102';
const busca = (s: string, q: string) => normal(s).includes(normal(q.trim()));
export function Simulador({
  empresas,
  atual,
  frota,
  inicial,
  estimada = false,
  demo = false,
}: {
  empresas: Empresa[];
  atual: number | null;
  frota: number;
  inicial?: string;
  estimada?: boolean;
  demo?: boolean;
}) {
  const [painel, ver] = useState(inicial ? 'individual' : 'geral');
  const [id, selecionar] = useState(inicial || '');
  const [modelo, modeloDe] = useState(padrao);
  const [grande, porte] = useState(false);
  const [isento, isentar] = useState(false);
  const [grupo, filtrar] = useState(0);
  const [q, buscar] = useState('');
  const [filtro, procurar] = useState('');
  const [quantidade, alterarFrota] = useState(frota);
  const [pagina, paginar] = useState(0);
  const empresa = empresas.find((e) => e.id === id);
  const [fase, mudar] = useState<Fase>(
    empresa && !['sem_alvara', 'provisorio'].includes(empresa.situacao) ? 'renovacao' : 'abertura',
  );
  const [linhas, atualizar] = useState<Linha[]>(() => sugerir(empresa?.cnaes ?? [padrao], fase).linhas);
  const [erro, avisar] = useState('');
  const [limite, mais] = useState(20);
  const base = useMemo(() => projetar(empresas), [empresas]);
  const parcelas = useMemo(()=>{
    const conferir = {abertura:0, renovacao:0, fiscalizacao:0, fiscalizacaoInicial:0, renovacaoVencida:0};
    for(const e of base){
      if(e.anual===null) continue;
      for(const t of calcular(sugerir(e.cnaes,'renovacao').linhas).memoria){
        if(t.grupo===2) conferir.renovacao+=t.total;
        else conferir.fiscalizacao+=t.total;
      }
      if(e.regularizacao===null) continue;
      for(const t of calcular(sugerir(e.cnaes,e.situacao==='vencido'?'renovacao':'abertura').linhas).memoria){
        if(t.grupo===1) conferir.abertura+=t.total;
        else if(t.grupo===2) conferir.renovacaoVencida+=t.total;
        else conferir.fiscalizacaoInicial+=t.total;
      }
    }
    return conferir;
  },[base]);
  const mapeados = base.filter((e) => e.anual !== null);
  const anual = base.reduce((s, e) => s + (e.anual ?? 0), 0);
  const irregular = base.reduce((s, e) => s + (e.regularizacao ?? 0), 0);
  const veiculos = quantidade * itens.get('194.31')!.centavos;
  const exibidos = base.filter((e) => busca([e.nome, ...e.cnaes, e.motivo, e.situacao].join(' '), filtro));
  const bloqueio = empresa ? impedimento(empresa) : '';
  const { pendentes } = sugerir(empresa?.cnaes ?? (modelo ? [modelo] : []), fase, grande);
  const { memoria, total: valor } = calcular(bloqueio ? [] : linhas, isento);
  const resumo: [string, number | null, string][] = [
    [
      'Base atual',
      atual,
      demo
        ? 'LC 367/2014 • porte mínimo e UFIM estimada de 2026'
        : estimada
          ? 'LC 367/2014 • UFIM estimada'
          : 'LC 367/2014 • estabelecimentos',
    ],
    ['Minuta anual', anual, mapeados.length + ' de ' + base.length + ' cadastros com sugestão completa'],
    ['Regularização', irregular, 'Abertura ou renovação e fiscalização nos casos irregulares'],
    ['Transporte', veiculos, quantidade + ' veículos × R$ 166,54'],
  ];
  function carregar(novoId: string, perfil: string, f: Fase, g: boolean) {
    const cadastro = empresas.find((e) => e.id === novoId);
    selecionar(novoId);
    modeloDe(perfil);
    mudar(f);
    porte(g);
    isentar(false);
    atualizar(sugerir(cadastro?.cnaes ?? [perfil], f, g).linhas);
    avisar('');
    buscar('');
    filtrar(0);
    mais(20);
    ver('individual');
  }
  function definir(novas: Linha[]) {
    try {
      calcular(novas);
      atualizar(novas);
      avisar('');
    } catch (e) {
      avisar(e instanceof Error ? e.message : 'Confira os itens.');
    }
  }
  const filtrados = tabela.filter((t) => (!grupo || t.grupo === grupo) && busca(t.codigo + ' ' + t.nome, q));
  const titulo = empresa?.nome ?? perfis[modelo]?.[0] ?? 'Serviços avulsos';
  const individual = painel === 'individual';
  return (
    <div className="visa-relatorio">
      <div className="cabeca">
        <div>
          <h1>Simulador de taxas</h1>
          <p className="apoio">
            {versao}
            {demo ? ' • Cadastros fictícios' : ''}
          </p>
        </div>
        <Exportar
          arquivo={individual ? 'memoria-cururupu' : 'cenarios-cururupu'}
          abas={
            individual
              ? [
                  {
                    nome: 'Simulação',
                    cabecalho: ['Cenário', 'Perfil', 'Fase', 'Condição', 'Total (R$)'],
                    linhas: [
                      [versao, titulo, fase, bloqueio || (isento ? 'Isenção simulada' : 'Hipótese'), valor / 100],
                    ],
                  },
                  {
                    nome: 'Memória',
                    cabecalho: [
                      'Item G',
                      'Descrição',
                      'Unidade',
                      'Qtd.',
                      'Referência (R$)',
                      'Total (R$)',
                      'Pág. minuta',
                      'Pág. G',
                    ],
                    linhas: memoria.map((t) => [
                      t.codigo,
                      t.nome,
                      t.unidade,
                      t.quantidade,
                      t.centavos / 100,
                      t.total / 100,
                      t.pagina,
                      t.tabela,
                    ]),
                  },
                ]
              : [
                  {
                    nome: 'Cenários',
                    cabecalho: ['Simulação sem cobrança', 'Valor (R$)', 'Cobertura'],
                    linhas: [...resumo.map(([s, n, d]) => [s, n === null ? null : n / 100, d]),['Minuta anual com transporte',(anual+veiculos)/100,demo?'Demonstração fictícia':'Simulação parcial']],
                  },
                  {
                    nome: 'Cadastros',
                    cabecalho: [
                      'Nome',
                      'CNAEs',
                      'Situação',
                      'Porte',
                      'Itens anuais G',
                      'Anual (R$)',
                      'Regularização (R$)',
                      'Revisão',
                    ],
                    linhas: base.map((e) => [
                      e.nome,
                      e.cnaes.join(', '),
                      e.situacao,
                      e.porte,
                      e.codigos,
                      e.anual === null ? null : e.anual / 100,
                      e.regularizacao === null ? null : e.regularizacao / 100,
                      e.motivo,
                    ]),
                  },
                  {
                    nome: 'Referências',
                    cabecalho: [
                      'Item',
                      'Grupo',
                      'Atividade',
                      'Valor G (R$)',
                      'Unidade',
                      'Regra',
                      'Pág. minuta',
                      'Pág. G',
                    ],
                    linhas: tabela.map((t) => [
                      t.codigo,
                      grupos[t.grupo],
                      t.nome,
                      t.centavos / 100,
                      t.unidade,
                      t.regra,
                      t.pagina,
                      t.tabela,
                    ]),
                  },
                ]
          }
        />
      </div>
      <div className="acoes-visa sem-imprimir">
        {[
          ['geral', 'Projeção municipal'],
          ['individual', 'Cálculo individual'],
        ].map(([k, n]) => (
          <button key={k} className={'botao' + (painel === k ? '' : ' secundario')} onClick={() => ver(k)}>
            {n}
          </button>
        ))}
      </div>
      <p className="aviso info">
        Simulação sem emissão de DAM. As referências da Tabela G dependem de validação da atividade, do porte, da
        competência e das isenções. As faixas do grupo 3 aguardam regulamentação.
      </p>
      {!individual ? (
        <>
          <section className="bloco visa-caixa">
            <h2>Como chegamos à projeção</h2>
            <p>{mapeados.length} de {base.length} estabelecimentos calculados. {base.length-mapeados.length} fora da soma, com motivo na lista.</p>
            <div className="grade-2">
              <div><strong>Receita anual com transporte</strong>
                <p>Renovação · {moeda(parcelas.renovacao)}<br/>Fiscalização · {moeda(parcelas.fiscalizacao)}<br/>Veículos · {quantidade} × {moeda(itens.get('194.31')!.centavos)} = {moeda(veiculos)}</p>
                <b>Total · {moeda(anual+veiculos)}</b></div>
              <div><strong>Regularização dos estabelecimentos</strong>
                <p>Abertura · {moeda(parcelas.abertura)}<br/>Renovação vencida · {moeda(parcelas.renovacaoVencida)}<br/>Fiscalização · {moeda(parcelas.fiscalizacaoInicial)}</p>
                <b>Total · {moeda(irregular)}</b></div>
            </div>
            <p className="pequeno">Cenários alternativos. Cadastro inicial e primeira emissão ficam fora dos totais. A referência 211.01 é de segunda via.</p>
          </section>
          <div className="numeros">
            {resumo.map(([s, n, d]) => (
              <div key={s}>
                <span>{s}</span>
                <b>{total(n)}</b>
                <span>{d}</span>
              </div>
            ))}
          </div>
          <section className="bloco visa-caixa">
            <div className="visa-total">
              <div>
                <span>Minuta anual com transporte</span>
                <h2>{moeda(anual + veiculos)}</h2>
              </div>
              <div className="campo">
                <label htmlFor="frota">Veículos elegíveis na hipótese</label>
                <input
                  type="number"
                  id="frota"
                  min={0}
                  max={1000000}
                  value={quantidade}
                  onChange={(e) => alterarFrota(Math.min(1000000, Math.max(0, Math.trunc(+e.target.value))))}
                />
              </div>
            </div>
            <p className="pequeno mudo">
              {demo?'A frota de 1.240 veículos é uma estimativa do relatório técnico. Os estabelecimentos são exemplos fictícios.':'A frota inicial considera alimentos, cargas mistas e água.'} A regularização é um cenário separado. A
              base atual inclui todos os estabelecimentos calculados pelo sistema. A minuta considera apenas os
              mapeados e presume renovação anual. Não inclui atos avulsos. Confira a cobertura antes de comparar.
            </p>
          </section>
          <section className="bloco visa-caixa">
            <h2>Conferência por estabelecimento</h2>
            <div className="campo sem-imprimir">
              <input
                aria-label="Buscar cadastro"
                placeholder="Nome, CNAE, situação ou pendência"
                value={filtro}
                onChange={(e) => {
                  procurar(e.target.value);
                  paginar(0);
                }}
              />
            </div>
            <div className="visa-scroll">
              <table className="visa-tabela">
                <thead>
                  <tr>
                    <th>Estabelecimento</th>
                    <th>Itens anuais ou pendência</th>
                    <th>Anual</th>
                    <th>Regularização</th>
                  </tr>
                </thead>
                <tbody>
                  {exibidos.slice(pagina * 25, pagina * 25 + 25).map((e) => (
                    <tr key={e.id}>
                      <td>
                        <button
                          className="visa-link"
                          onClick={() =>
                            carregar(
                              e.id,
                              padrao,
                              ['sem_alvara', 'provisorio'].includes(e.situacao) ? 'abertura' : 'renovacao',
                              false,
                            )
                          }
                        >
                          {e.nome}
                        </button>
                        <small>{e.cnaes.map(cnae).join(' • ')}</small>
                      </td>
                      <td>{e.motivo || e.codigos}</td>
                      <td>{total(e.anual)}</td>
                      <td>{total(e.regularizacao)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
            <div className="acoes-visa">
              <span>
                {exibidos.length} cadastros • página {pagina + 1}
              </span>
              {pagina > 0 && (
                <button className="botao secundario" onClick={() => paginar(pagina - 1)}>
                  Anterior
                </button>
              )}
              {exibidos.length > (pagina + 1) * 25 && (
                <button className="botao secundario" onClick={() => paginar(pagina + 1)}>
                  Próxima
                </button>
              )}
            </div>
          </section>
        </>
      ) : (
        <>
          <section className="bloco visa-caixa">
            <div className="visa-total">
              <div>
                <h2>{titulo}</h2>
                <span>
                  {empresa
                    ? [empresa.porte, empresa.risco, ...empresa.cnaes.map(cnae)].join(' • ')
                    : 'Hipótese de enquadramento'}{' '}
                  • {fase === 'abertura' ? 'Abertura' : fase === 'renovacao' ? 'Renovação' : 'Serviços'}
                </span>
              </div>
              <b aria-live="polite">{moeda(valor)}</b>
            </div>
            <div className="visa-campos sem-imprimir">
              <label className="campo">
                Perfil ou cadastro
                <select
                  value={empresa ? id : modelo}
                  onChange={(e) => {
                    const v = e.target.value;
                    carregar(v.length > 7 ? v : '', v.length > 7 ? padrao : v, fase, false);
                  }}
                >
                  <option value="">Seleção manual</option>
                  <optgroup label="Exemplos por CNAE">
                    {Object.entries(perfis).map(([c, p]) => (
                      <option key={c} value={c}>
                        {p[0]} • {cnae(c)}
                      </option>
                    ))}
                  </optgroup>
                  <optgroup label="Cadastro municipal">
                    {empresas.map((e) => (
                      <option key={e.id} value={e.id}>
                        {e.nome}
                      </option>
                    ))}
                  </optgroup>
                </select>
              </label>
              <label className="campo">
                Momento do cálculo
                <select value={fase} onChange={(e) => carregar(id, modelo, e.target.value as Fase, grande)}>
                  <option value="abertura">Abertura</option>
                  <option value="renovacao">Renovação anual</option>
                  <option value="servicos">Serviços avulsos</option>
                </select>
              </label>
            </div>
            <div className="acoes-visa sem-imprimir">
              {(empresa?.cnaes ?? [modelo]).some((c) => ['5611201', '4711302'].includes(c)) && (
                <label>
                  <input
                    type="checkbox"
                    checked={grande}
                    onChange={(e) => carregar(id, modelo, fase, e.target.checked)}
                  />{' '}
                  Grande porte e classe A
                </label>
              )}
              <label>
                <input type="checkbox" checked={isento} onChange={(e) => isentar(e.target.checked)} /> Simular
                isenção integral
              </label>
              {fase === 'abertura' && !linhas.some((l) => l.codigo === '217.07') && !bloqueio && (
                <button
                  className="botao secundario"
                  onClick={() => definir([...linhas, { codigo: '217.07', quantidade: 1 }])}
                >
                  Incluir cadastro inicial
                </button>
              )}
            </div>
            {bloqueio ? (
              <p className="aviso info">{bloqueio}. Cálculo suspenso.</p>
            ) : (
              <>
                {(pendentes.length > 0 || !!empresa?.pendencias?.length) && (
                  <p className="aviso info">
                    Cálculo parcial. Confira {[...pendentes, ...(empresa?.pendencias ?? [])].join(', ')} antes de
                    usar o resultado.
                  </p>
                )}
                <p className="pequeno mudo">
                  Uma licença por cenário. A fiscalização soma atividades distintas. Trocar o perfil, o porte ou o
                  momento restaura as sugestões. Confira os itens antes de exportar.
                </p>
                {isento && <p>Isenção integral simulada</p>}
                <div className="visa-scroll">
                  <table className="visa-tabela">
                    <thead>
                      <tr>
                        <th>Memória de cálculo</th>
                        <th>Quantidade</th>
                        <th>Referência</th>
                        <th>Subtotal</th>
                        <th className="sem-imprimir" />
                      </tr>
                    </thead>
                    <tbody>
                      {memoria.map((t) => (
                        <tr key={t.codigo}>
                          <td>
                            {t.nome}
                            <small>
                              G {t.codigo} • pág. {t.tabela} · Minuta pág. {t.pagina} · {t.unidade}
                              {t.regra === 'faixa' ? ' • faixa' : ''}
                            </small>
                          </td>
                          <td>
                            {t.grupo > 3 || t.unidade === 'cômodo' ? (
                              <input
                                type="number"
                                aria-label={'Quantidade ' + t.codigo}
                                min={t.unidade === 'm²' ? 0.01 : 1}
                                step={t.unidade === 'm²' ? 0.01 : 1}
                                key={t.codigo + '-' + t.quantidade}
                                defaultValue={t.quantidade}
                                onBlur={(e) => {
                                  const n = +e.target.value;
                                  const novas = linhas.map((l) =>
                                    l.codigo === t.codigo ? { ...l, quantidade: n } : l,
                                  );
                                  try {
                                    calcular(novas);
                                  } catch {
                                    e.target.value = String(t.quantidade);
                                  }
                                  definir(novas);
                                }}
                              />
                            ) : (
                              1
                            )}
                          </td>
                          <td>{moeda(t.centavos)}</td>
                          <td>{moeda(t.total)}</td>
                          <td className="sem-imprimir">
                            <button
                              className="visa-link"
                              onClick={() => definir(linhas.filter((l) => l.codigo !== t.codigo))}
                            >
                              Retirar
                            </button>
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
                {!memoria.length && <p>Escolha itens no catálogo abaixo.</p>}
              </>
            )}
            {erro && (
              <p role="alert" className="aviso erro">
                {erro}
              </p>
            )}
          </section>
          {!bloqueio && (
            <section className="bloco visa-caixa sem-imprimir">
              <h2>Catálogo da minuta</h2>
              <div className="visa-campos">
                <label className="campo">
                  Buscar por nome ou código
                  <input
                    value={q}
                    onChange={(e) => {
                      buscar(e.target.value);
                      mais(20);
                    }}
                    placeholder="Ex. padaria, 194.31, vistoria"
                  />
                </label>
                <label className="campo">
                  Grupo
                  <select
                    value={grupo}
                    onChange={(e) => {
                      filtrar(+e.target.value);
                      mais(20);
                    }}
                  >
                    {grupos.map((n, i) => (
                      <option key={n} value={i}>
                        {n}
                      </option>
                    ))}
                  </select>
                </label>
              </div>
              <p>{filtrados.length} referências</p>
              {filtrados.slice(0, limite).map((t) => {
                const escolhido = linhas.some((l) => l.codigo === t.codigo);
                const errado = t.grupo <= 2 && (fase === 'servicos' || t.grupo !== (fase === 'abertura' ? 1 : 2));
                return (
                  <div className="visa-item" key={t.codigo}>
                    <div>
                      <strong>{t.codigo}</strong> · {t.nome}
                      <small>
                        {grupos[t.grupo]} • {moeda(t.centavos)} por {t.unidade} • G pág. {t.tabela}
                      </small>
                    </div>
                    <button
                      className="botao secundario"
                      disabled={escolhido || errado || t.regra === 'revisar'}
                      onClick={() =>
                        definir([
                          ...linhas.filter((l) => t.grupo > 2 || itens.get(l.codigo)!.grupo > 2),
                          { codigo: t.codigo, quantidade: 1 },
                        ])
                      }
                    >
                      {escolhido
                        ? 'Incluído'
                        : errado
                          ? 'Outra fase'
                          : t.regra === 'revisar'
                            ? 'Em revisão'
                            : t.grupo < 3
                              ? 'Usar licença'
                              : 'Incluir'}
                    </button>
                  </div>
                );
              })}
              {limite < filtrados.length && (
                <button className="botao secundario" onClick={() => mais(limite + 30)}>
                  Mostrar mais
                </button>
              )}
            </section>
          )}
        </>
      )}
    </div>
  );
}
