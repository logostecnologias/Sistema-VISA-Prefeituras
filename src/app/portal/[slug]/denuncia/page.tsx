import { notFound } from 'next/navigation';
import { prefeituraDoPortal } from '@/lib/servico';
import { FormDenuncia } from './FormDenuncia';
import { enviarDenuncia } from '../../acoes';

export const metadata = { title: 'Fazer uma denúncia' };

export default async function Denunciar({ params }: { params: Promise<{ slug: string }> }) {
  const { slug } = await params;
  const pref = await prefeituraDoPortal(slug);
  if (!pref) notFound();
  return (
    <div style={{ maxWidth: 720 }}>
      <div className="cabeca">
        <div>
          <h1>Fazer uma denúncia</h1>
          <p className="apoio">
            Avise a Vigilância Sanitária de {pref.nome} sobre situações que colocam a saúde em risco. Você não precisa
            se identificar. Com o protocolo, acompanha a apuração.
          </p>
        </div>
      </div>
      <FormDenuncia slug={slug} enviar={enviarDenuncia.bind(null, slug)} />
    </div>
  );
}
