import { redirect } from 'next/navigation';

export const metadata = { title: 'Verificar alvará sanitário' };

async function ir(form: FormData) {
  'use server';
  const codigo = String(form.get('codigo') ?? '').trim().toUpperCase().replace(/[^A-Z0-9-]/g, '');
  if (codigo) redirect(`/verificar/${codigo}`);
}

export default function Verificar() {
  return (
    <main className="documento-tela">
      <article className="folha" style={{ maxWidth: 560 }}>
        <h1 style={{ marginTop: 0 }}>Verificar alvará sanitário</h1>
        <p className="mudo" style={{ margin: '8px 0 24px' }}>
          Digite o código que aparece ao lado do QR code, no rodapé do alvará ou da licença provisória.
        </p>
        <form action={ir} className="form">
          <div className="campo">
            <label htmlFor="codigo">Código de verificação</label>
            <input id="codigo" name="codigo" placeholder="Ex.: 4F2A-9C1B-07DE" autoCapitalize="characters" required />
          </div>
          <button className="botao">Verificar</button>
        </form>
      </article>
    </main>
  );
}
