'use client';

import { useActionState } from 'react';
import { emitirAlvara } from '@/app/acoes';

export function FormAlvara({
  estabelecimentoId, solicitacaoId, validade, atividades,
}: { estabelecimentoId: string; solicitacaoId?: string; validade: string; atividades: string }) {
  const [estado, acao, enviando] = useActionState(emitirAlvara, undefined);
  return (
    <form action={acao} className="form bloco" style={{ padding: 20 }}>
      <input type="hidden" name="estabelecimento_id" value={estabelecimentoId} />
      {solicitacaoId && <input type="hidden" name="solicitacao_id" value={solicitacaoId} />}
      <div className="campo">
        <label htmlFor="atividades">Atividades licenciadas</label>
        <textarea id="atividades" name="atividades" rows={3} defaultValue={atividades} />
        <span className="ajuda">Aparecem no alvará impresso.</span>
      </div>
      <div className="campo" style={{ maxWidth: 260 }}>
        <label htmlFor="valida_ate">Válido até</label>
        <input id="valida_ate" name="valida_ate" type="date" defaultValue={validade} required />
      </div>
      <p className="pequeno mudo">
        Depois de emitido, o alvará não pode ser editado, só cancelado com motivo. Ele recebe um código de
        verificação que qualquer pessoa confere pelo QR code.
      </p>
      {estado?.erro && <p className="aviso erro" role="alert">{estado.erro}</p>}
      <button className="botao" disabled={enviando}>{enviando ? 'Emitindo…' : 'Emitir alvará'}</button>
    </form>
  );
}
