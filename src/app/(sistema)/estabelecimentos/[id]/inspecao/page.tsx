import {contexto,pode} from '@/lib/contexto';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { supabaseServidor } from '@/lib/supabase';
import { nomeDe, endereco } from '@/lib/formato';
import { FormInspecao, type Roteiro } from './FormInspecao';

export const metadata = { title: 'Registrar inspeção' };

export default async function Inspecao({
  params, searchParams,
}: { params: Promise<{ id: string }>; searchParams: Promise<{ pedido?: string; denuncia?: string }> }) {
  const { id } = await params;
  const ctx=await contexto();
  if(!pode.fiscalizar(ctx.papel))notFound();
  const { pedido, denuncia } = await searchParams;
  const sb = await supabaseServidor();
  const { data: e } = await sb.from('estabelecimentos')
    .select('id, nome_fantasia, razao_social, cnpj, logradouro, numero, bairro').eq('id', id).eq('municipio_id',ctx.municipio.id).maybeSingle();
  if (!e) notFound();
  const [{ data: roteiros }, { data: sugerido }, { data: p }, { data: d }] = await Promise.all([
    sb.from('roteiros').select('id, codigo, nome, base_legal, itens').eq('ativo', true).order('nome'),
    sb.rpc('roteiro_sugerido', { p_estabelecimento: id }),
    pedido ? sb.from('solicitacoes').select('id, protocolo').eq('id', pedido).eq('estabelecimento_id', id).eq('municipio_id', ctx.municipio.id).maybeSingle() : Promise.resolve({ data: null }),
    denuncia ? sb.from('denuncias').select('id, protocolo').eq('id', denuncia).eq('municipio_id', ctx.municipio.id).maybeSingle() : Promise.resolve({ data: null }),
  ]);
  const voltar = p ? `/pedidos/${p.id}` : d ? `/denuncias/${d.id}` : '';
  return (
    <div style={{ maxWidth: 760 }}>
      <p className="pequeno" style={{ marginBottom: 14 }}>
        <Link href={voltar || `/estabelecimentos/${id}`}>{p ? `Pedido ${p.protocolo}` : d ? `Denúncia ${d.protocolo}` : nomeDe(e)}</Link>
      </p>
      <div className="cabeca">
        <div>
          <h1>{p ? 'Registrar vistoria' : 'Registrar inspeção'}</h1>
          <p className="apoio">{nomeDe(e)}{endereco(e) && `, ${endereco(e)}`}</p>
        </div>
      </div>
      <FormInspecao
        estabelecimentoId={id}
        chaveRascunho={['visa',ctx.usuario.id,ctx.municipio.id,id,p?.id,d?.id].join(':')}
        idInicial={crypto.randomUUID()}
        roteiros={(roteiros ?? []) as Roteiro[]}
        sugerido={(sugerido as string | null) ?? null}
        solicitacaoId={p?.id}
        denunciaId={d?.id}
        voltar={voltar}
      />
    </div>
  );
}
