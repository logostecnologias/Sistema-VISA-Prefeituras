import Link from 'next/link';
import { notFound, redirect } from 'next/navigation';
import { contexto, pode } from '@/lib/contexto';
import { supabaseServidor } from '@/lib/supabase';
import { nomeDe, endereco, cnpj } from '@/lib/formato';
import { FormAcao } from '@/components/FormAcao';
import { lavrarAuto } from '@/app/acoes-gestao';

export const metadata = { title: 'Lavrar auto' };

export default async function LavrarAuto({
  params, searchParams,
}: { params: Promise<{ id: string }>; searchParams: Promise<{ tipo?: string; inspecao?: string }> }) {
  const { id } = await params;
  const { tipo = 'infracao', inspecao } = await searchParams;
  const ctx = await contexto();
  if (!pode.fiscalizar(ctx.papel)) redirect(`/estabelecimentos/${id}`);
  const sb = await supabaseServidor();
  const { data: e } = await sb.from('estabelecimentos')
    .select('id, nome_fantasia, razao_social, cnpj, logradouro, numero, bairro').eq('id', id).eq('municipio_id', ctx.municipio.id).maybeSingle();
  if (!e) notFound();
  const prazoDefesa = (ctx.municipio as { prazo_defesa_dias?: number }).prazo_defesa_dias ?? 15;
  return (
    <div style={{ maxWidth: 720 }}>
      <p className="pequeno" style={{ marginBottom: 14 }}><Link href={`/estabelecimentos/${id}`}>{nomeDe(e)}</Link></p>
      <div className="cabeca">
        <div>
          <h1>Lavrar auto ou termo</h1>
          <p className="apoio">{nomeDe(e)}, CNPJ {cnpj(e.cnpj)}, {endereco(e)}</p>
        </div>
      </div>
      <p className="aviso info" style={{ marginBottom: 16 }}>
        Depois de lavrado, o documento recebe número sequencial e não pode ser alterado, só ter o andamento registrado
        (cumprido, defesa, penalidade, cancelado com motivo). No auto de infração, o prazo de defesa é de {prazoDefesa} dias.
        As notificações de inspeção com exigências são lavradas sozinhas.
      </p>
      <div className="bloco" style={{ padding: 20 }}>
        <FormAcao
          acao={lavrarAuto}
          ocultos={{ estabelecimento_id: id, ...(inspecao ? { inspecao_id: inspecao } : {}) }}
          botao="Lavrar"
          campos={[
            { nome: 'tipo', rotulo: 'Documento', tipo: 'opcoes', padrao: tipo,
              opcoes: [['notificacao', 'Termo de Notificação'], ['infracao', 'Auto de Infração Sanitária'],
                ['interdicao', 'Termo de Interdição'], ['apreensao', 'Termo de Apreensão e Inutilização']] },
            { nome: 'descricao', rotulo: 'Irregularidades constatadas', tipo: 'area', obrigatorio: true,
              ajuda: 'Descreva o fato com local, data e o que foi visto. Na apreensão, liste produtos, quantidades e lotes.' },
            { nome: 'base_legal', rotulo: 'Dispositivos legais infringidos',
              ajuda: 'Ex.: Lei nº 6.437/1977, art. 10, IV; RDC Anvisa nº 216/2004, item 4.1.3; Código Sanitário Municipal.' },
            { nome: 'prazo', rotulo: 'Prazo para correção (notificação/interdição)', tipo: 'data' },
            { nome: 'penalidade', rotulo: 'Penalidade proposta (auto de infração)', ajuda: 'Advertência, multa, interdição… (Lei nº 6.437/1977, art. 2º)' },
            { nome: 'valor_multa', rotulo: 'Valor da multa (R$)', tipo: 'numero' },
            { nome: 'recebido_por', rotulo: 'Recebido por (nome e documento de quem assinou ou "recusou-se a assinar")' },
            { nome: 'testemunhas', rotulo: 'Testemunhas (se houve recusa)' },
          ]}
        />
      </div>
    </div>
  );
}
