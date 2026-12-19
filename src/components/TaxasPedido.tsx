'use client';
import { useActionState, useState } from 'react';
import { taxaProcesso } from '@/app/(sistema)/pedidos/taxas';
import { reais } from '@/lib/formato';

export const modalidades = {
  abertura: 'Abertura do processo', fiscalizacao: 'Fiscalização', emissao: 'Emissão de alvará sanitário'
};
type Tarifa = {id:string; codigo:string; descricao:string; base_legal:string; valor:number; modalidade_pedido:keyof typeof modalidades};
export function CadastroTaxa({municipio}:{municipio:string}) {
  const [r,acao,pendente]=useActionState(taxaProcesso,undefined);
  return <details className="bloco" style={{padding:18,marginBottom:18}}>
    <summary style={{cursor:'pointer'}}><strong>Configurar taxa por pedido</strong></summary>
    <p className="apoio">Cadastre apenas valores aprovados pelo município. Confira se já existe cobrança anual para o mesmo fato. Segunda via e cadastro são serviços distintos.</p>
    <form action={acao} className="form">
      <input type="hidden" name="municipio" value={municipio}/>
      <label className="campo">Modalidade<select name="modalidade" required defaultValue="">
        <option value="">Escolha a modalidade</option>
        {Object.entries(modalidades).map(([k,v])=><option key={k} value={k}>{v}</option>)}
      </select></label>
      <div className="grade-2">{Object.entries({codigo:'Código local',codigo_receita:'Código da receita',descricao:'Atividade e enquadramento',base_legal:'Base legal e item',valor:'Valor fixo em R$'}).map(([k,v])=>
        <label key={k} className="campo">{v}<input name={k} maxLength={k==='codigo_receita'?30:250} required inputMode={k==='valor'?'decimal':'text'}/></label>)}</div>
      <button disabled={pendente} className="botao">Cadastrar taxa municipal</button>
    </form>
    {r&&<p role="status" className={'aviso '+(r.erro?'erro':'ok')}>{r.erro||r.ok}</p>}
  </details>;
}
export function TaxasPedido({municipio,pedido,tarifas,inicial}:{municipio:string;pedido:string;tarifas:Tarifa[];inicial:boolean}) {
  const [r,acao,pendente]=useActionState(taxaProcesso,undefined);
  const [ids,marcar]=useState<string[]>([]);
  const total=tarifas.filter(t=>ids.includes(t.id)).reduce((a,t)=>a+Math.round(t.valor*100),0);
  return <form action={acao} className="form">
    <input type="hidden" name="municipio" value={municipio}/>
    <input type="hidden" name="centavos" value={total}/>
    <input type="hidden" name="pedido" value={pedido}/>
    <p>Escolha somente os atos aplicáveis. Confira cobranças anteriores e inclua cada atividade fiscalizada uma única vez.</p>
    {Object.entries(modalidades).map(([k,v])=>{
      const opcoes=tarifas.filter(t=>t.modalidade_pedido===k);
      return <div key={k}><strong>{v}</strong>
        {k==='abertura'&&!inicial?<p>Não se aplica à renovação ou alteração.</p>:!opcoes.length?<p className="pequeno">Sem tarifa disponível para lançamento.</p>:opcoes.map(t=>
          <label key={t.id} style={{display:'flex',gap:10,paddingBlock:6,alignItems:'center'}}>
            <input style={{width:'auto'}} type="checkbox" name="taxa" value={t.id} checked={ids.includes(t.id)}
              onChange={e=>marcar(e.target.checked?[...ids.filter(id=>k==='fiscalizacao'||!opcoes.some(o=>o.id===id)),t.id]:ids.filter(id=>id!==t.id))}/>
            <span>{t.codigo} · {t.descricao} · {reais(t.valor)}<br/><small>{t.base_legal}</small></span>
          </label>)}</div>;
    })}
    {total>0&&<><label className="campo">Justificativa do enquadramento e das dispensas
      <textarea name="motivo" required minLength={5} maxLength={800}/></label>
      <button className="botao" disabled={pendente}>Confirmar lançamento de {reais(total/100)}</button></>}
    {r&&<p role="status" className={'aviso '+(r.erro?'erro':'ok')}>{r.erro||r.ok}</p>}
  </form>;
}
