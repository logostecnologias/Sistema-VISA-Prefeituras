import { supabaseServidor } from '@/lib/supabase';
import Link from 'next/link';
import { contexto } from '@/lib/contexto';
import { FormLicenca } from '@/components/FormLicenca';
import { registrarPedidoEquipe } from '@/app/acoes-gestao';
import { TEXTO_DECLARACAO } from '@/lib/declaracao';

export const metadata = { title: 'Registrar pedido' };

export default async function NovoPedido({searchParams}:{searchParams:Promise<{empresa?:string}>}) {
  const ctx = await contexto();
  const {empresa} = await searchParams;
  const cadastro = empresa ? (await (await supabaseServidor()).from('estabelecimentos')
    .select('cnpj').eq('municipio_id',ctx.municipio.id).eq('id',empresa).maybeSingle()).data : null;
  const m = ctx.municipio as typeof ctx.municipio & { provisoria_medio_risco?: boolean; provisoria_dias?: number; texto_autodeclaracao?: string | null };
  return (
    <div style={{ maxWidth: 820 }}>
      <p className="pequeno" style={{ marginBottom: 14 }}><Link href="/pedidos">Pedidos de licença</Link></p>
      <div className="cabeca">
        <div>
          <h1>Registrar pedido</h1>
          <p className="apoio">
            Para pedidos recebidos no balcão ou que chegaram pelo Empresa Fácil/REDESIM. O requerente recebe protocolo e
            código para acompanhar pelo portal.
          </p>
        </div>
      </div>
      <FormLicenca inicial={cadastro?.cnpj ?? undefined}
        slug={ctx.municipio.slug}
        modo="equipe"
        provisoria={m.provisoria_medio_risco ?? false}
        provisoriaDias={m.provisoria_dias ?? 180}
        declaracao={m.texto_autodeclaracao ?? TEXTO_DECLARACAO}
        enviar={registrarPedidoEquipe}
      />
    </div>
  );
}
