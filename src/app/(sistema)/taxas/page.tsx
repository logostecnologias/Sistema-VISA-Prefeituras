import { ProjecaoMunicipal, irregular } from '@/components/ProjecaoMunicipal';
import { ProjecaoSaoMateus } from '@/components/ProjecaoSaoMateus';
import { CadastroTaxa } from '@/components/TaxasPedido';
import Link from 'next/link';
import { contexto, pode } from '@/lib/contexto';
import { supabaseServidor } from '@/lib/supabase';
import { reais, numero, RISCO, PORTE } from '@/lib/formato';
import {FormAcao} from '@/components/FormAcao';
import {codigoReceita} from '../gestao/acoes';
import { FormTaxa } from './FormTaxa';
import type { Porte, Risco } from '@/lib/tipos';

export const metadata = { title: 'Taxas e receita' };

type Taxa = {
  codigo_receita: string | null;
  id: string; codigo: string; descricao: string; base_legal: string | null; aplica_a: string; cobranca: string;
  modalidade_pedido?: string; calculo: string; valor: number; riscos: Risco[]; tipo: string; em_unidade_fiscal: boolean; cnaes: string[];
  padrao: boolean; valores_porte: Record<Porte, number> | null; tabela: string | null; item: string | null;
};
type Receita = { situacao: string; risco: Risco; estabelecimentos: number; valor: number };

const GRUPOS: { titulo: string; nota: string; filtro: (t: Taxa) => boolean }[] = [
  { titulo: 'Licença (alvará)', nota: 'Cobrada na abertura e em cada renovação. Vale o item da atividade de maior valor.',
    filtro: (t) => t.tipo === 'licenca' && t.aplica_a === 'estabelecimento' },
  { titulo: 'Fiscalização', nota: 'Cobrada junto com a licença. Atividade sem item próprio paga o item geral, pelo porte.',
    filtro: (t) => t.tipo === 'fiscalizacao' && t.aplica_a === 'estabelecimento' },
  { titulo: 'Veículos', nota: 'Por veículo, todo ano.', filtro: (t) => t.aplica_a === 'veiculo' },
  { titulo: 'Cobradas quando acontecem', nota: '2ª via, mudanças e inspeção a pedido.',
    filtro: (t) => t.tipo === 'evento' && t.aplica_a !== 'veiculo' },
  { titulo: 'Outras', nota: 'Por risco do estabelecimento.', filtro: (t) => t.tipo === 'outra' && t.aplica_a !== 'veiculo' },
];

export default async function Taxas() {
  const ctx = await contexto();
  const sb = await supabaseServidor();
  const m = ctx.municipio.id;
  const ano = new Date().getFullYear();
  const riscos: Risco[] = ['alto', 'medio', 'baixo'];

  const [{ data: taxas }, { data: receita }, { data: uf }, { data: mun }] = await Promise.all([
    sb.from('taxas').select('*').eq('municipio_id', m).eq('ativa', true).order('ordem').order('codigo'),
    sb.rpc('receita_estimada', { p_municipio: m }),
    sb.from('unidades_fiscais').select('ano, valor, ato, estimado').eq('municipio_id', m).lte('ano', ano)
      .order('ano', { ascending: false }).limit(1).maybeSingle(),
    sb.from('municipios').select('unidade_fiscal_sigla').eq('id', m).maybeSingle(),
  ]);
  const lista = (taxas ?? []) as Taxa[];
  const linhas = (receita ?? []) as Receita[];
  const sigla = mun?.unidade_fiscal_sigla ?? 'UF';
  const valorUf = uf ? Number(uf.valor) : 1;

  const soma = (f: (r: Receita) => boolean, campo: 'valor' | 'estabelecimentos') =>
    linhas.filter(f).reduce((s, r) => s + Number(r[campo]), 0);
  const recorrente = soma(() => true, 'valor');
  const regularizacao = soma(irregular, 'valor');
  const nIrregulares = soma(irregular, 'estabelecimentos');
  const editar = pode.configurar(ctx.papel);
  const emReais = (t: Taxa, qtd: number) => (t.em_unidade_fiscal ? qtd * valorUf : qtd);

  return (
    <>
      {editar && <CadastroTaxa municipio={m}/>}
      <div className="cabeca">
        <div>
          <h1>Taxas e receita</h1>
          {ctx.municipio.slug==='cururupu' && <Link className="botao" style={{marginTop:12}} href="/taxas/simulador">Simular a minuta de 2026</Link>}
          <p className="apoio">
            Valores do Código Tributário de {ctx.municipio.nome}. Cada estabelecimento tem as taxas calculadas pelas
            suas atividades e pelo porte. A estimativa soma o que cada um deve por ano.
          </p>
        </div>
      </div>

      {ctx.municipio.slug === 'saomateus' ? <ProjecaoSaoMateus /> : <ProjecaoMunicipal nome={ctx.municipio.nome} receita={receita} />}
      {(ctx.municipio.slug === 'saomateus' ? lista.length > 0 : uf) && <section className="panorama" style={{ marginBottom: 28 }}>
        {ctx.municipio.slug === 'saomateus' && <p className="frase" style={{ fontSize: 'var(--fs-5)', maxWidth: '28ch' }}>
          <span className="fraco">Regularizar os {numero(nIrregulares)} estabelecimentos irregulares rende </span>
          <span className="destaque">{reais(regularizacao)}</span>
          <span className="fraco">. Com todos em dia, a receita anual é de </span>{reais(recorrente)}.
        </p>}
        <p className="pequeno mudo" style={{ marginTop: 12 }}>
          {uf ? (
            <>
              {sigla} {uf.ano}: {valorUf.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL', minimumFractionDigits: 4 })}
              {uf.estimado ? ' (estimada pelo IGP-M; confirme com o decreto do ano)' : uf.ato ? ` (${uf.ato})` : ''}.{' '}
            </>
          ) : null}
          Não inclui estabelecimentos de competência estadual, veículos nem taxas por evento.
        </p>
      </section>}

      <div className="grade-2">
        <div style={{ display: 'grid', gap: 20 }}>
          {GRUPOS.map((g) => {
            const doGrupo = lista.filter(g.filtro);
            if (!doGrupo.length) return null;
            return (
              <section className="bloco" key={g.titulo}>
                <header><div><h2>{g.titulo}</h2><p>{g.nota}{editar ? ' Altere o valor e salve.' : ''}</p></div></header>
                <ul className="lista">
                  {doGrupo.map((t) => {
                    const unidade = t.em_unidade_fiscal ? sigla : 'R$';
                    return (
                      <li key={t.id} style={{ padding: '14px 20px' }}>
                        {t.calculo === 'por_porte' && t.valores_porte ? (
                          <>
                            <span>{t.descricao}</span>
                            <table className="tabela" style={{ marginTop: 8 }}>
                              <tbody>
                                {(Object.keys(PORTE) as Porte[]).map((p) => (
                                  <tr key={p}>
                                    <td>{PORTE[p]}</td>
                                    <td style={{ textAlign: 'right' }}>{numero(Number(t.valores_porte![p] ?? 0))} {unidade}</td>
                                    <td style={{ textAlign: 'right' }}>{reais(emReais(t, Number(t.valores_porte![p] ?? 0)))}</td>
                                  </tr>
                                ))}
                              </tbody>
                            </table>
                            {editar&&<FormAcao acao={codigoReceita} ocultos={{municipio:m,id:t.id,acao:t.id}} campos={[{nome:'codigo',rotulo:'Código da receita no SIA',padrao:t.codigo_receita??'',obrigatorio:true}]} botao="Salvar código" secundario/>}
                          </>
                        ) : editar ? (
                          <FormTaxa taxa={t} unidade={unidade} />
                        ) : (
                          <div style={{ display: 'flex', justifyContent: 'space-between', gap: 12 }}>
                            <span>{t.descricao}</span>
                            <span className="valor">{numero(Number(t.valor))} {unidade}</span>
                          </div>
                        )}
                        <p className="pequeno mudo" style={{ marginTop: 6 }}>
                          {t.calculo !== 'por_porte' && t.em_unidade_fiscal && `${reais(emReais(t, Number(t.valor)))} · `}
                          {t.modalidade_pedido && <strong>Por pedido · {t.modalidade_pedido} · {t.base_legal} · </strong>}
                          {t.tabela ? `Tabela ${t.tabela}, item ${t.item}` : t.riscos.map((r) => RISCO[r].toLowerCase()).join(', ')}
                          {t.padrao && ' · vale quando nenhuma atividade tem item próprio'}
                          {!t.padrao && (t.tipo === 'licenca' || t.tipo === 'fiscalizacao') && t.aplica_a === 'estabelecimento' &&
                            (t.cnaes.length ? ` · CNAE ${t.cnaes.join(', ')}` : ' · a VISA escolhe no estabelecimento')}
                        </p>
                      </li>
                    );
                  })}
                </ul>
              </section>
            );
          })}
          {!lista.length && <p className="vazio">Nenhuma taxa cadastrada para {ctx.municipio.nome}.</p>}
        </div>

        <section className="bloco">
          <header><div><h2>Base de cálculo</h2><p>Estabelecimentos que o município licencia.</p></div></header>
          <table className="tabela">
            <thead>
              <tr>
                <th>Risco</th>
                <th style={{ textAlign: 'right' }}>Precisam de alvará</th>
                <th style={{ textAlign: 'right' }}>Irregulares</th>
                <th style={{ textAlign: 'right' }}>Receita anual</th>
              </tr>
            </thead>
            <tbody>
              {riscos.map((r) => (
                <tr key={r}>
                  <td>{RISCO[r]}</td>
                  <td style={{ textAlign: 'right' }}>{numero(soma((x) => x.risco === r, 'estabelecimentos'))}</td>
                  <td style={{ textAlign: 'right' }}>{numero(soma((x) => x.risco === r && irregular(x), 'estabelecimentos'))}</td>
                  <td style={{ textAlign: 'right' }}>{reais(soma((x) => x.risco === r, 'valor'))}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </section>
      </div>
    </>
  );
}
