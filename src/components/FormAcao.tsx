'use client';

import { useActionState } from 'react';
import type { Estado } from '@/app/acoes';

export type Campo = {
  nome: string; rotulo: string; tipo?: 'texto' | 'area' | 'data' | 'opcoes' | 'arquivo' | 'numero';
  opcoes?: [string, string][]; obrigatorio?: boolean; ajuda?: string; padrao?: string; accept?: string;
};

/**
 * Formulário curto de uma ação (tramitar pedido, concluir denúncia, andamento de auto…).
 * Com "abrir", fica recolhido atrás de um botão.
 */
export function FormAcao({
  acao, ocultos, campos = [], botao, abrir, perigo = false, secundario = false,
}: {
  acao: (e: Estado, f: FormData) => Promise<Estado>;
  ocultos: Record<string, string>;
  campos?: Campo[];
  botao: string;
  abrir?: string;
  perigo?: boolean;
  secundario?: boolean;
}) {
  const [estado, enviar, enviando] = useActionState(acao, undefined);
  const form = (
    <form action={enviar} className={abrir ? 'painel-acao' : 'form'}>
      {Object.entries(ocultos).map(([k, v]) => <input key={k} type="hidden" name={k} value={v} />)}
      {campos.map((c) => (
        <div className="campo" key={c.nome}>
          <label htmlFor={`${ocultos.acao ?? 'a'}-${c.nome}`}>{c.rotulo}</label>
          {c.tipo === 'area' ? (
            <textarea id={`${ocultos.acao ?? 'a'}-${c.nome}`} name={c.nome} rows={3} required={c.obrigatorio} defaultValue={c.padrao} />
          ) : c.tipo === 'opcoes' ? (
            <select id={`${ocultos.acao ?? 'a'}-${c.nome}`} name={c.nome} required={c.obrigatorio} defaultValue={c.padrao ?? ''}>
              {!c.padrao && <option value="" disabled>Escolha</option>}
              {c.opcoes?.map(([v, r]) => <option key={v} value={v}>{r}</option>)}
            </select>
          ) : (
            <input id={`${ocultos.acao ?? 'a'}-${c.nome}`} name={c.nome} required={c.obrigatorio} defaultValue={c.padrao}
              type={c.tipo === 'data' ? 'date' : c.tipo === 'arquivo' ? 'file' : 'text'}
              inputMode={c.tipo === 'numero' ? 'decimal' : undefined}
              accept={c.accept} multiple={c.tipo === 'arquivo'} />
          )}
          {c.ajuda && <span className="ajuda">{c.ajuda}</span>}
        </div>
      ))}
      {estado?.erro && <p className="aviso erro" role="alert">{estado.erro}</p>}
      {estado?.ok && !abrir && <p className="aviso ok" role="status">{estado.ok}</p>}
      <div><button className={`botao${perigo ? ' perigo' : secundario ? ' secundario' : ''}`} disabled={enviando}>{enviando ? 'Aguarde…' : botao}</button></div>
    </form>
  );
  if (!abrir) return form;
  return (
    <details>
      <summary className={`botao${perigo ? ' perigo' : ' secundario'}`}>{abrir}</summary>
      {form}
    </details>
  );
}
