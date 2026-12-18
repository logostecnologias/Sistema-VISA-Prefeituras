'use client';

import { useActionState } from 'react';
import { gerarLancamentos } from '@/app/acoes-gestao';

const SITUACOES: [string, string, boolean][] = [
  ['em_dia', 'Alvará em dia', true],
  ['vencendo', 'Alvará vencendo', true],
  ['vencido', 'Alvará vencido', true],
  ['provisorio', 'Licença provisória', true],
  ['sem_alvara', 'Nunca tiveram alvará', false],
];

export function FormGerar({ ano, vencimento }: { ano: number; vencimento: string }) {
  const [estado, acao, enviando] = useActionState(gerarLancamentos, undefined);
  return (
    <form action={acao} className="form">
      <input type="hidden" name="exercicio" value={ano} />
      <fieldset className="campo" style={{ border: 0, padding: 0, margin: 0 }}>
        <legend style={{ fontWeight: 650, fontSize: 'var(--fs-1)', marginBottom: 6 }}>Lançar para estabelecimentos com</legend>
        <div className="opcoes">
          {SITUACOES.map(([v, r, marcado]) => (
            <label key={v}><input type="checkbox" name="situacoes" value={v} defaultChecked={marcado} /> {r}</label>
          ))}
        </div>
        <span className="ajuda">
          &quot;Nunca tiveram alvará&quot; inclui empresas que podem nem saber que precisam de licença: avalie antes de lançar
          em massa (CTM, arts. 205 a 207, inscrição de ofício).
        </span>
      </fieldset>
      <div className="campo" style={{ maxWidth: 220 }}>
        <label htmlFor="vencimento">Vencimento</label>
        <input id="vencimento" name="vencimento" type="date" defaultValue={vencimento} required />
      </div>
      {estado?.erro && <p className="aviso erro" role="alert">{estado.erro}</p>}
      {estado?.ok && <p className="aviso ok" role="status">{estado.ok}</p>}
      <div><button className="botao" disabled={enviando}>{enviando ? 'Calculando…' : `Gerar lançamentos de ${ano}`}</button></div>
    </form>
  );
}
