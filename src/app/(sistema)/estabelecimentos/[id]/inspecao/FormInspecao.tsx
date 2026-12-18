'use client';

import { useActionState, useState, useRef } from 'react';
import { registrarInspecao } from '@/app/acoes';

const RESULTADOS = [
  ['satisfatorio', 'Satisfatório'],
  ['com_exigencias', 'Com exigências'],
  ['interditado', 'Interditado'],
  ['fechado', 'Fechado no momento'],
  ['nao_localizado', 'Não localizado'],
] as const;

export type Roteiro = {
  id: string; codigo: string; nome: string; base_legal: string | null;
  itens: { id: string; grupo: string; texto: string; critico?: boolean }[];
};

export function FormInspecao({
  chaveRascunho,idInicial,estabelecimentoId, roteiros, sugerido, solicitacaoId, denunciaId, voltar,
}: {
  chaveRascunho:string;idInicial:string;estabelecimentoId: string; roteiros: Roteiro[]; sugerido: string | null;
  solicitacaoId?: string; denunciaId?: string; voltar?: string;
}) {
  const [estado, acao, enviando] = useActionState(registrarInspecao, undefined);
  const [resultado, setResultado] = useState('');
  const [roteiroId, setRoteiroId] = useState(sugerido ?? '');
  const [marcas, setMarcas] = useState<Record<string, string>>({});
  const roteiro = roteiros.find((r) => r.id === roteiroId);
  const grupos = roteiro ? [...new Set(roteiro.itens.map((i) => i.grupo))] : [];
  const nc = roteiro?.itens.filter((i) => marcas[i.id] === 'NC') ?? [];
  const avaliados = Object.values(marcas).filter((v) => v !== 'NA').length;
  const conformes = Object.values(marcas).filter((v) => v === 'C').length;
  // identificador gerado no aparelho: reenviar o mesmo formulário não duplica a inspeção
  const [idOffline,identificar] = useState(idInicial);
  const formulario=useRef<HTMLFormElement>(null);
  const [aviso,informe]=useState('');
  function guardar(){
    try{
      const dados=Object.fromEntries([...new FormData(formulario.current!).entries()].filter(([k,v])=>typeof v==='string'&&!k.startsWith('$')&&k!=='voltar'));
      sessionStorage.setItem(chaveRascunho,JSON.stringify(dados));
      informe('Rascunho salvo nesta aba sem as fotos. Envie quando voltar a ter internet.');
    }catch{informe('Falha ao salvar. Mantenha o formulário aberto.');}
  }
  function recuperar(){
   try{
    const r=JSON.parse(sessionStorage.getItem(chaveRascunho)??'null') as Record<string,string>|null;
    if(!r){informe('Não há rascunho nesta aba.');return;}
    identificar(r.id_offline);setRoteiroId(r.roteiro_id??'');setResultado(r.resultado??'');
    setMarcas(Object.fromEntries(Object.entries(r).filter(([k])=>k.startsWith('item:')).map(([k,v])=>[k.slice(5),v])));
    requestAnimationFrame(()=>{
      const form=formulario.current;
      if(!form)return;
      for(const k of ['motivo','observacoes','exigencias','prazo_exigencias']){
       const campo=form.elements.namedItem(k);
       if(campo instanceof HTMLSelectElement||campo instanceof HTMLTextAreaElement||campo instanceof HTMLInputElement)campo.value=r[k]??'';
      }
      form.querySelectorAll<HTMLInputElement>('input[type=radio]').forEach(el=>{el.checked=r[el.name]===el.value});
    });
    informe('Rascunho recuperado. Revise os dados e anexe as fotos antes de enviar.');
   }catch{informe('Não foi possível recuperar o rascunho.');}
  }

  return (
    <form ref={formulario} action={acao} onSubmit={event=>{if(!navigator.onLine){event.preventDefault();guardar();}}} className="form bloco" style={{ padding: 20 }}>
      <details><summary>Trabalhar sem internet</summary>
       <p className="pequeno">Abra a vistoria com internet e mantenha a aba aberta. O rascunho contém somente os campos de texto e o roteiro. Fotos precisam ser anexadas no envio.</p>
       <div className="acoes-visa">
        <button type="button" className="botao secundario" onClick={guardar}>Salvar rascunho</button>
        <button type="button" className="botao secundario" onClick={recuperar}>Recuperar</button>
        <button type="button" className="botao secundario" onClick={()=>{sessionStorage.removeItem(chaveRascunho);informe('Rascunho apagado.')}}>Apagar rascunho</button>
       </div>
      </details>
      {aviso&&<p className="aviso info" role="status">{aviso}</p>}
      <input type="hidden" name="estabelecimento_id" value={estabelecimentoId} />
      <input type="hidden" name="id_offline" value={idOffline} />
      {solicitacaoId && <input type="hidden" name="solicitacao_id" value={solicitacaoId} />}
      {denunciaId && <input type="hidden" name="denuncia_id" value={denunciaId} />}
      {voltar && <input type="hidden" name="voltar" value={voltar} />}

      <div className="campo">
        <label htmlFor="motivo">Motivo da visita</label>
        <select id="motivo" name="motivo" defaultValue={solicitacaoId ? 'licenciamento' : denunciaId ? 'denuncia' : 'rotina'}>
          <option value="rotina">Rotina</option>
          <option value="licenciamento">Pedido de alvará ou renovação</option>
          <option value="denuncia">Denúncia</option>
          <option value="retorno">Retorno para conferir exigências</option>
        </select>
      </div>

      <div className="campo">
        <label htmlFor="roteiro_id">Roteiro de inspeção</label>
        <select id="roteiro_id" name="roteiro_id" value={roteiroId} onChange={(e) => { setRoteiroId(e.target.value); setMarcas({}); }}>
          <option value="">Sem roteiro</option>
          {roteiros.map((r) => <option key={r.id} value={r.id}>{r.nome}</option>)}
        </select>
        {roteiro?.base_legal && <span className="ajuda">{roteiro.base_legal}. Marque C (conforme), NC (não conforme) ou NA (não se aplica).</span>}
      </div>

      {roteiro && (
        <div className="checklist">
          {grupos.map((g) => (
            <fieldset key={g}>
              <legend>{g}</legend>
              {roteiro.itens.filter((i) => i.grupo === g).map((i) => (
                <div className="check-item" key={i.id}>
                  <span className="texto">{i.id} {i.texto}{i.critico && <span className="critico">CRÍTICO</span>}</span>
                  <span className="cnc" role="radiogroup" aria-label={i.texto}>
                    {(['C', 'NC', 'NA'] as const).map((v) => (
                      <label key={v} className={v.toLowerCase()}>
                        <input type="radio" name={`item:${i.id}`} value={v} checked={marcas[i.id] === v}
                          onChange={() => setMarcas((m) => ({ ...m, [i.id]: v }))} />
                        {v}
                      </label>
                    ))}
                  </span>
                </div>
              ))}
            </fieldset>
          ))}
          <p className="aviso info">
            {avaliados ? `${Math.round((100 * conformes) / avaliados)}% de conformidade nos ${avaliados} itens avaliados.` : 'Nenhum item avaliado ainda.'}
            {nc.some((i) => i.critico) && ' Há item crítico não conforme.'}
          </p>
        </div>
      )}

      <fieldset className="campo" style={{ border: 0, padding: 0, margin: 0 }}>
        <legend style={{ fontWeight: 650, fontSize: 'var(--fs-1)', marginBottom: 6 }}>Resultado</legend>
        <div className="opcoes">
          {RESULTADOS.map(([v, r]) => (
            <label key={v}>
              <input type="radio" name="resultado" value={v} required onChange={() => setResultado(v)} /> {r}
            </label>
          ))}
        </div>
      </fieldset>

      {(resultado === 'com_exigencias' || resultado === 'interditado') && (
        <div className="linha">
          <div className="campo" style={{ gridColumn: '1 / -1' }}>
            <label htmlFor="exigencias">Exigências feitas</label>
            <textarea id="exigencias" name="exigencias" rows={4} required={resultado === 'com_exigencias'}
              key={nc.map((i) => i.id).join()}
              defaultValue={nc.map((i) => `- ${i.texto}`).join('\n')}
              placeholder="Ex.: instalar tela milimétrica na cozinha; apresentar certificado de dedetização" />
            <span className="ajuda">Vira o Termo de Notificação, numerado, com o prazo abaixo.</span>
          </div>
          <div className="campo">
            <label htmlFor="prazo">Prazo para cumprir</label>
            <input id="prazo" name="prazo_exigencias" type="date" />
          </div>
        </div>
      )}

      <div className="campo">
        <label htmlFor="observacoes">Observações</label>
        <textarea id="observacoes" name="observacoes" rows={3} />
      </div>

      <div className="campo">
        <label htmlFor="fotos">Fotos</label>
        <input id="fotos" name="fotos" type="file" accept="image/*" capture="environment" multiple />
        <span className="ajuda">No celular, abre a câmera. Pode anexar mais de uma.</span>
      </div>

      {estado?.erro && <p className="aviso erro" role="alert">{estado.erro}</p>}
      <button className="botao" disabled={enviando}>{enviando ? 'Registrando…' : 'Registrar inspeção'}</button>
    </form>
  );
}
