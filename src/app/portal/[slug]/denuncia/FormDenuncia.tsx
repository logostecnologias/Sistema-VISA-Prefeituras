'use client';

import Link from 'next/link';
import { useState } from 'react';
import { CATEGORIA_DENUNCIA } from '@/lib/formato';
import type { ResultadoDenuncia } from '@/lib/portal';

export function FormDenuncia({ slug, enviar }: { slug: string; enviar: (f: FormData) => Promise<ResultadoDenuncia> }) {
  const [identificar, setIdentificar] = useState(false);
  const [ocupado, setOcupado] = useState(false);
  const [erro, setErro] = useState('');
  const [ok, setOk] = useState<Extract<ResultadoDenuncia, { protocolo: string }> | null>(null);

  async function aoEnviar(ev: React.FormEvent<HTMLFormElement>) {
    ev.preventDefault();
    setErro('');
    setOcupado(true);
    try {
      const r = await enviar(new FormData(ev.currentTarget));
      if ('erro' in r) setErro(r.erro);
      else { setOk(r); window.scrollTo({ top: 0 }); }
    } finally {
      setOcupado(false);
    }
  }

  if (ok) {
    return (
      <div className="comprovante" role="status">
        <h2 style={{ fontSize: 'var(--fs-4)' }}>Denúncia registrada</h2>
        <div className="codigos">
          <div><span>Protocolo</span><b>{ok.protocolo}</b></div>
          <div><span>Código de acompanhamento</span><b>{ok.token}</b></div>
        </div>
        <p>
          <strong>Anote os dois códigos.</strong> Com eles você vê a resposta da Vigilância Sanitária e envia mais
          fotos em <Link href={`/portal/${slug}/acompanhar`}>Acompanhar protocolo</Link>.
        </p>
        {ok.aviso && <p className="aviso erro">{ok.aviso}</p>}
      </div>
    );
  }

  return (
    <form onSubmit={aoEnviar} className="form bloco" style={{ padding: 20 }}>
      <input className="escondido" name="site" tabIndex={-1} autoComplete="off" aria-hidden="true" />
      <div className="campo">
        <label htmlFor="categoria">Qual é o problema?</label>
        <select id="categoria" name="categoria" required defaultValue="">
          <option value="" disabled>Escolha</option>
          {Object.entries(CATEGORIA_DENUNCIA).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
        </select>
      </div>
      <div className="campo">
        <label htmlFor="descricao">O que está acontecendo</label>
        <textarea id="descricao" name="descricao" rows={5} required minLength={15} maxLength={4000}
          placeholder="Conte o que viu, quando e com que frequência. Quanto mais detalhe, mais rápida a apuração." />
      </div>
      <div className="linha">
        <div className="campo"><label htmlFor="estabelecimento">Nome do estabelecimento</label><input id="estabelecimento" name="estabelecimento" maxLength={200} /></div>
        <div className="campo"><label htmlFor="cnpj">CNPJ (se souber)</label><input id="cnpj" name="cnpj" maxLength={20} /></div>
      </div>
      <div className="linha">
        <div className="campo"><label htmlFor="local">Endereço ou ponto de referência</label><input id="local" name="local" required maxLength={300} /></div>
        <div className="campo"><label htmlFor="bairro">Bairro</label><input id="bairro" name="bairro" maxLength={100} /></div>
      </div>
      <div className="campo">
        <label htmlFor="fotos">Fotos (opcional)</label>
        <input id="fotos" type="file" name="foto" accept="image/*" multiple />
        <span className="ajuda">Até 10 MB cada.</span>
      </div>
      <label className="declaracao" style={{ background: 'var(--fundo)' }}>
        <input type="checkbox" name="identificar" value="sim" checked={identificar} onChange={(e) => setIdentificar(e.target.checked)} />
        <span>Quero me identificar para a Vigilância Sanitária poder falar comigo. Sem marcar, a denúncia é anônima.</span>
      </label>
      {identificar && (
        <div className="linha">
          <div className="campo"><label htmlFor="nome">Seu nome</label><input id="nome" name="nome" required maxLength={150} /></div>
          <div className="campo"><label htmlFor="contato">Telefone ou e-mail</label><input id="contato" name="contato" required maxLength={150} /></div>
        </div>
      )}
      <p className="pequeno mudo">
        Seus dados ficam só com a Vigilância Sanitária e não são mostrados ao estabelecimento denunciado.
      </p>
      {erro && <p className="aviso erro" role="alert">{erro}</p>}
      <div><button className="botao" disabled={ocupado}>{ocupado ? 'Enviando…' : 'Enviar denúncia'}</button></div>
    </form>
  );
}
