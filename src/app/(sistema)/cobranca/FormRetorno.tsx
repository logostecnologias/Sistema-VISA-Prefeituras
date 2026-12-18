'use client';

import { useActionState } from 'react';
import { importarRetorno } from '@/app/acoes-gestao';

export function FormRetorno() {
  const [estado, acao, enviando] = useActionState(importarRetorno, undefined);
  const ok = estado?.resultado?.filter((r) => r.ok).length ?? 0;
  const falhas = estado?.resultado?.filter((r) => !r.ok) ?? [];
  return (
    <form action={acao} className="form">
      <div className="campo">
        <label htmlFor="arquivo">Arquivo CSV</label>
        <input id="arquivo" name="arquivo" type="file" accept=".csv,.txt,text/csv" required />
        <span className="ajuda">
          Primeira linha com os nomes das colunas: <b>identificador</b> (o mesmo do arquivo exportado), <b>valor_pago</b>,{' '}
          <b>data_pagamento</b> e, se houver, <b>documento</b> (nº do DAM). Sem identificador, use <b>cnpj</b>,{' '}
          <b>exercicio</b> e <b>codigo_receita</b>.
        </span>
      </div>
      {estado?.erro && <p className="aviso erro" role="alert">{estado.erro}</p>}
      {estado?.resultado && (
        <div className={`aviso ${falhas.length ? 'info' : 'ok'}`} role="status">
          <strong>{estado.arquivo}: {ok} pagamento(s) registrado(s).</strong>
          {falhas.length > 0 && (
            <ul style={{ margin: '6px 0 0', paddingLeft: 18 }}>
              {falhas.slice(0, 30).map((f) => <li key={f.linha}>Linha {f.linha + 1}{f.identificador && ` (${f.identificador})`}: {f.resultado}</li>)}
              {falhas.length > 30 && <li>e mais {falhas.length - 30}…</li>}
            </ul>
          )}
        </div>
      )}
      <div><button className="botao" disabled={enviando}>{enviando ? 'Lendo o arquivo…' : 'Registrar pagamentos'}</button></div>
    </form>
  );
}
