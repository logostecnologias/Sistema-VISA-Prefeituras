import Link from 'next/link';
import { redirect } from 'next/navigation';
import { supabaseServico, slugDoEndereco } from '@/lib/servico';

export const metadata = { title: 'Portal da Vigilância Sanitária' };

/** No endereço da prefeitura vai direto ao portal dela; no domínio raiz, lista os municípios. */
export default async function Portal() {
  const slug = await slugDoEndereco();
  if (slug) redirect(`/portal/${slug}`);
  const { data } = await supabaseServico().from('municipios').select('slug, nome, uf, portal_ativo')
    .eq('ativo', true).order('nome');
  const lista = (data ?? []).filter((m) => m.portal_ativo !== false);
  return (
    <main className="aviso-pagina">
      <div style={{ maxWidth: 520, width: '100%' }}>
        <h1>Portal da Vigilância Sanitária</h1>
        <p style={{ marginBottom: 18 }}>Escolha o município.</p>
        <ul className="lista bloco">
          {lista.map((m) => (
            <li key={m.slug}><Link className="item" style={{ gridTemplateColumns: '1fr auto' }} href={`/portal/${m.slug}`}>
              <span className="nome">{m.nome} - {m.uf}</span><span className="lado">→</span>
            </Link></li>
          ))}
          {!lista.length && <li className="vazio">Nenhum portal disponível.</li>}
        </ul>
      </div>
    </main>
  );
}
