'use client';

import { useState } from 'react';
import { reais, numero } from '@/lib/formato';

const taxas = ['Abertura', 'Fiscalização', 'Alvará sanitário', 'Licenciamento de veículos'];
const padrao = ['723', '1', '87,37', '663,44', '328,00', '166,54'];
const moeda = (centavos: number) => reais(centavos / 100);

export function ProjecaoSaoMateus() {
  const [campos, editar] = useState(padrao);
  const [anual, definirAnual] = useState(true);
  const valido = campos.every((campo, i) => {
    if (i < 2) return /^[0-9]+$/.test(campo) && Number(campo) <= (i === 0 ? 1000000 : 100);
    return /^[0-9]{1,5}([,.][0-9]{1,2})?$/.test(campo);
  });
  const empresas = Number(campos[0]);
  const porEmpresa = Number(campos[1]);
  const linhas = taxas.map((nome, i) => {
    const valor = Math.round(Number(campos[i + 2].replace(',', '.')) * 100);
    const quantidade = i === 3 ? porEmpresa : 1;
    return { nome, valor, quantidade, subtotal: valor * quantidade, recorrente: i > 0 && (i !== 3 || anual) };
  });
  const unitario = linhas.reduce((soma, linha) => soma + linha.subtotal, 0);
  const recorrente = linhas.reduce((soma, linha) => soma + (linha.recorrente ? linha.subtotal : 0), 0);
  return (
    <section className="bloco visa-caixa" style={{ marginBottom: 24, minWidth: 0 }}>
      <h2>Projeção de arrecadação sanitária</h2>
      <p className="apoio">São Mateus do Maranhão · Cenário ilustrativo com quantidades e valores estimados.</p>
      {valido ? <>
        <div className="visa-total" style={{ marginBlock: 16 }} aria-live="polite">
          <div><span>Primeiro ano</span><h2>{moeda(unitario * empresas)}</h2></div>
          <div><span>Por ano a partir do segundo</span><h2>{moeda(recorrente * empresas)}</h2></div>
        </div>
        <p>{numero(empresas)} empresas × {moeda(unitario)} por empresa no primeiro ano. Frota estimada de {numero(empresas * porEmpresa)} veículos.</p>
        <div style={{ overflowX: 'auto' }}>
          <table style={{ width: '100%', fontVariantNumeric: 'tabular-nums', textAlign: 'right' }}>
            <thead><tr>{['Taxa','Quantidade','Por unidade','Primeiro ano','Anos seguintes'].map((nome,i) =>
              <th key={nome} style={{ padding: 10, textAlign: i ? 'right' : 'left' }}>{nome}</th>)}</tr></thead>
            <tbody>{linhas.map(linha => <tr key={linha.nome}>
              <td style={{ textAlign: 'left', padding: 10 }}>{linha.nome}</td>
              <td>{numero(linha.quantidade * empresas)}</td><td>{moeda(linha.valor)}</td>
              <td>{moeda(linha.subtotal * empresas)}</td><td>{linha.recorrente ? moeda(linha.subtotal * empresas) : '—'}</td>
            </tr>)}</tbody>
            <tfoot><tr><th colSpan={3} style={{textAlign:'left',padding:10}}>Total estimado</th>
              <td><strong>{moeda(unitario * empresas)}</strong></td><td><strong>{moeda(recorrente * empresas)}</strong></td></tr></tfoot>
          </table>
        </div>
        <p className="pequeno">Abertura única. Fiscalização e alvará anuais. Licenciamento de veículos {anual ? 'anual' : 'apenas no primeiro ano'}. A projeção considera pagamento integral das mesmas empresas.</p>
      </> : <p role="alert">Use quantidades inteiras de 0 a 1 milhão de empresas e até 100 veículos por empresa. Valores de R$ 0 a R$ 99.999,99, sem separador de milhar.</p>}
      <details className="sem-imprimir" style={{marginTop:16}}>
        <summary style={{cursor:'pointer'}}><strong>Ajustar cenário</strong></summary>
        <p className="pequeno">Os ajustes valem apenas nesta tela. As cobranças municipais seguem a tabela cadastrada.</p>
        <div className="grade-2">
          {['Empresas','Veículos por empresa',...taxas.map(t=>t+' (R$)')].map((rotulo,i)=>
            <label key={rotulo} className="campo">{rotulo}
              <input value={campos[i]} inputMode={i<2?'numeric':'decimal'} onChange={e=>editar(campos.map((v,j)=>i===j?e.target.value:v))}/>
            </label>)}
        </div>
        <div className="acoes-visa" style={{marginTop:14}}>
          <label><input type="checkbox" checked={anual} onChange={e=>definirAnual(e.target.checked)}/> Licenciamento anual de veículos</label>
          <button className="botao secundario" onClick={()=>{editar(padrao);definirAnual(true)}}>Restaurar cenário</button>
        </div>
      </details>
    </section>
  );
}
