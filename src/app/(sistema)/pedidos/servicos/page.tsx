import { contexto, pode } from '@/lib/contexto';
import { supabaseServidor } from '@/lib/supabase';
import { servicos, andamento } from '@/lib/servicos';
import { FormAcao } from '@/components/FormAcao';
import { cnpj, data } from '@/lib/formato';
import { revalidatePath } from 'next/cache';
import type { Estado } from '@/app/acoes';
import Link from 'next/link';
async function responder(_: Estado, f: FormData): Promise<Estado> {
  'use server';
  const { municipio: m, papel } = await contexto();
  if (!pode.configurar(papel) || m.id !== f.get('municipio')) return { erro: 'Sem permissão.' };
  const sb = await supabaseServidor();
  const { error } = await sb.rpc('atender_servico', {
    p_municipio: m.id,
    p_id: f.get('id'),
    p_resposta: f.get('resposta'),
    p_situacao: f.get('situacao'),
  });
  if (error) return { erro: error.message };
  revalidatePath('/pedidos/servicos');
  return { ok: 'Resposta registrada.' };
}
export default async function FilaServicos({
  searchParams,
}: {
  searchParams: Promise<{ fim?: string; pagina?: string }>;
}) {
  const { municipio: m, papel } = await contexto(),
    sb = await supabaseServidor();
  const { fim, pagina } = await searchParams;
  const n = Math.max(1, parseInt(pagina || '1') || 1);
  const { data: lista, error } = await sb
    .from('servicos_sanitarios')
    .select('id,protocolo,servico,cnpj,contato,descricao,recebido_em,situacao,resposta')
    .eq('municipio_id', m.id)
    .in('situacao', fim ? ['concluido', 'indeferido'] : ['analise', 'recebido'])
    .order('recebido_em', { ascending: !fim })
    .range((n - 1) * 20, n * 20);
  return (
    <div className="visa-relatorio">
      <h1>Serviços sanitários</h1>
      <div className="acoes-visa">
        <Link href="/pedidos">Licenças</Link>
        <Link href="/pedidos/servicos">Em aberto</Link>
        <Link href="?fim=1">Encerrados</Link>
      </div>
      {error ? (
        <p className="aviso erro">A fila não está disponível. Confira a atualização do banco.</p>
      ) : (
        !lista.length && <p>Nenhum pedido nesta página.</p>
      )}
      {lista?.slice(0, 20).map((s) => (
        <section key={s.id} className="bloco visa-caixa">
          <h2>
            {s.protocolo} · {servicos[s.servico]}
          </h2>
          <p>
            {data(s.recebido_em)} • {cnpj(s.cnpj)} • {s.contato}
          </p>
          <p>{s.descricao}</p>
          <b>{andamento[s.situacao]}</b>
          <p>{s.resposta}</p>
          {!fim && pode.configurar(papel) && (
            <FormAcao
              acao={responder}
              ocultos={{ id: s.id, municipio: m.id, acao: s.id }}
              botao="Registrar resposta"
              campos={[
                {
                  nome: 'situacao',
                  rotulo: 'Andamento',
                  tipo: 'opcoes',
                  obrigatorio: true,
                  opcoes: Object.entries(andamento).slice(1),
                },
                { nome: 'resposta', rotulo: 'Resposta ao solicitante', tipo: 'area', obrigatorio: true },
              ]}
            />
          )}
        </section>
      ))}
      {n > 1 && <Link href={'?fim=' + (fim ? '1' : '') + '&pagina=' + (n - 1)}>Anterior</Link>}
      {lista && lista.length > 20 && <Link href={'?fim=' + (fim ? '1' : '') + '&pagina=' + (n + 1)}>Próxima</Link>}
    </div>
  );
}
