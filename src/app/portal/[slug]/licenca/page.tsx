import { notFound } from 'next/navigation';
import { prefeituraDoPortal } from '@/lib/servico';
import { FormLicenca } from '@/components/FormLicenca';
import { enviarPedido } from '../../acoes';
import { TEXTO_DECLARACAO } from '@/lib/declaracao';

export const metadata = { title: 'Pedir licença sanitária' };

export default async function PedirLicenca({ params }: { params: Promise<{ slug: string }> }) {
  const { slug } = await params;
  const pref = await prefeituraDoPortal(slug);
  if (!pref) notFound();
  return (
    <div style={{ maxWidth: 820 }}>
      <div className="cabeca">
        <div>
          <h1>Pedir ou renovar licença sanitária</h1>
          <p className="apoio">Leva cerca de 10 minutos. Tenha em mãos o cartão do CNPJ e os documentos em PDF ou foto.</p>
        </div>
      </div>
      <FormLicenca
        slug={slug}
        modo="portal"
        provisoria={pref.provisoria_medio_risco}
        provisoriaDias={pref.provisoria_dias}
        declaracao={pref.texto_autodeclaracao ?? TEXTO_DECLARACAO}
        enviar={enviarPedido.bind(null, slug)}
      />
    </div>
  );
}
