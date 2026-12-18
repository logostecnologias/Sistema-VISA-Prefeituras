import { notFound } from 'next/navigation';
import { prefeituraDoPortal } from '@/lib/servico';
import { Acompanhar } from './Acompanhar';
import { acompanhar, complementar } from '../../acoes';

export const metadata = { title: 'Acompanhar protocolo' };

export default async function AcompanharPagina({ params }: { params: Promise<{ slug: string }> }) {
  const { slug } = await params;
  const pref = await prefeituraDoPortal(slug);
  if (!pref) notFound();
  return (
    <div style={{ maxWidth: 760 }}>
      <div className="cabeca">
        <div>
          <h1>Acompanhar protocolo</h1>
          <p className="apoio">Pedido de licença (começa com P) ou denúncia (começa com D).</p>
        </div>
      </div>
      <Acompanhar slug={slug} buscar={acompanhar.bind(null, slug)} complementar={complementar.bind(null, slug)} />
    </div>
  );
}
