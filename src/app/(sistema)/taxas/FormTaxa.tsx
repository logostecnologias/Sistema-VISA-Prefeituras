'use client';

import { useActionState } from 'react';
import { salvarTaxa } from '@/app/acoes';

export function FormTaxa({ taxa, unidade = 'R$' }: { taxa: { id: string; descricao: string; valor: number; codigo_receita?: string | null }; unidade?: string }) {
  const [estado, acao, enviando] = useActionState(salvarTaxa, undefined);
  return (
    <form action={acao} className={unidade === 'R$' ? 'linha-taxa' : 'linha-taxa com-unidade'}>
      <input type="hidden" name="id" value={taxa.id} />
      <label className="sr-only" htmlFor={`d-${taxa.id}`}>Descrição</label>
      <input id={`d-${taxa.id}`} name="descricao" defaultValue={taxa.descricao} className="busca" style={{ border: 0, padding: 0, background: 'none' }} />
      <label className="sr-only" htmlFor={`v-${taxa.id}`}>{unidade === 'R$' ? 'Valor em reais' : `Valor em ${unidade}`}</label>
      <input id={`v-${taxa.id}`} name="valor" inputMode="decimal" className="busca" style={{ textAlign: 'right', padding: '6px 10px' }}
        defaultValue={Number(taxa.valor).toLocaleString('pt-BR', { minimumFractionDigits: unidade === 'R$' ? 2 : 0 })} />
      {unidade !== 'R$' && <span className="pequeno mudo">{unidade}</span>}
      <label className="sr-only" htmlFor={`r-${taxa.id}`}>Código da receita no SIA</label>
      <input id={`r-${taxa.id}`} name="codigo_receita" className="busca" placeholder="Cód. SIA" title="Código da receita no sistema de arrecadação (SIA)"
        defaultValue={taxa.codigo_receita ?? ''} maxLength={30} style={{ padding: '6px 10px' }} />
      <button className="botao secundario" disabled={enviando} style={{ padding: '6px 12px' }}>
        {enviando ? 'Salvando…' : estado?.ok ? 'Salvo' : 'Salvar'}
      </button>
      {estado?.erro && <p className="aviso erro" style={{ gridColumn: '1 / -1' }}>{estado.erro}</p>}
    </form>
  );
}
