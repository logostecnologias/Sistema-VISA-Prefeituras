import Link from 'next/link';
import { contexto } from '@/lib/contexto';
import { supabaseServidor } from '@/lib/supabase';
import { data, numero, TIPO_AUTO, SITUACAO_PEDIDO, CATEGORIA_DENUNCIA } from '@/lib/formato';

export const metadata = { title: 'Prazos' };

type Prazo = {
  origem: 'auto' | 'denuncia' | 'pedido'; id: string; estabelecimento_id: string | null; subtipo: string;
  referencia: string; descricao: string; prazo: string; responsavel_id: string | null;
};

const dias = (d: string) => Math.round((new Date(d + 'T12:00:00').getTime() - Date.now()) / 86400000);

export default async function Prazos({ searchParams }: { searchParams: Promise<{ minhas?: string }> }) {
  const { minhas } = await searchParams;
  const ctx = await contexto();
  const sb = await supabaseServidor();
  let q = sb.from('v_prazos').select('*').eq('municipio_id', ctx.municipio.id);
  if (minhas) q = q.eq('responsavel_id', ctx.usuario.id);
  const [{ data: lista }, { data: equipe }, { data: ests }] = await Promise.all([
    q.order('prazo').limit(300),
    sb.from('membros').select('user_id, nome').eq('municipio_id', ctx.municipio.id),
    sb.from('v_prazos').select('estabelecimento_id').eq('municipio_id', ctx.municipio.id).not('estabelecimento_id', 'is', null),
  ]);
  const ids = [...new Set((ests ?? []).map((e) => e.estabelecimento_id))];
  const { data: nomes } = ids.length
    ? await sb.from('estabelecimentos').select('id, nome_fantasia, razao_social').in('id', ids)
    : { data: [] as { id: string; nome_fantasia: string | null; razao_social: string | null }[] };
  const itens = (lista ?? []) as Prazo[];
  const vencidos = itens.filter((p) => dias(p.prazo) < 0);
  const semana = itens.filter((p) => dias(p.prazo) >= 0 && dias(p.prazo) <= 7);

  const href = (p: Prazo) => (p.origem === 'auto' ? `/auto/${p.id}` : p.origem === 'denuncia' ? `/denuncias/${p.id}` : `/pedidos/${p.id}`);
  const tipo = (p: Prazo) =>
    p.origem === 'auto' ? `${TIPO_AUTO[p.subtipo]?.rotulo ?? 'Auto'} ${p.referencia}${p.subtipo === 'infracao' ? ' (defesa)' : ''}`
    : p.origem === 'denuncia' ? `Denúncia ${p.referencia}` : `Pedido ${p.referencia}`;
  const sub = (p: Prazo) =>
    p.origem === 'pedido' ? SITUACAO_PEDIDO[p.subtipo] : p.origem === 'denuncia' ? CATEGORIA_DENUNCIA[p.subtipo] : null;

  return (
    <>
      <div className="cabeca">
        <div>
          <h1>Prazos</h1>
          <p className="apoio">
            Notificações e autos em aberto, prazos de defesa, denúncias em apuração e pedidos em análise, do mais
            atrasado para o mais distante.
          </p>
        </div>
      </div>
      <div className="numeros">
        <div><span>Vencidos</span><b style={{ color: vencidos.length ? 'var(--perigo)' : undefined }}>{numero(vencidos.length)}</b></div>
        <div><span>Vencem em 7 dias</span><b>{numero(semana.length)}</b></div>
        <div><span>Total em aberto</span><b>{numero(itens.length)}</b></div>
      </div>
      <nav className="pilulas" style={{ marginBottom: 18 }}>
        <Link href="/prazos" aria-current={!minhas ? 'true' : undefined}>Todos</Link>
        <Link href="/prazos?minhas=1" aria-current={minhas ? 'true' : undefined}>Só os meus</Link>
      </nav>
      <section className="bloco">
        <ul className="lista">
          {itens.map((p) => {
            const d = dias(p.prazo);
            const nome = nomes?.find((n) => n.id === p.estabelecimento_id);
            return (
              <li key={`${p.origem}-${p.id}`}>
                <Link className="item" href={href(p)} style={{ gridTemplateColumns: '1fr auto' }}>
                  <span>
                    <span className="nome">{tipo(p)}{nome && ` · ${nome.nome_fantasia || nome.razao_social}`}</span>
                    <span className="meta" style={{ display: 'block' }}>
                      {sub(p) && `${sub(p)} · `}{p.descricao.length > 140 ? p.descricao.slice(0, 140) + '…' : p.descricao}
                    </span>
                    {p.responsavel_id && <span className="meta">{equipe?.find((m) => m.user_id === p.responsavel_id)?.nome}</span>}
                  </span>
                  <span className="lado">
                    <b style={{ color: d < 0 ? 'var(--perigo)' : d <= 7 ? 'var(--atencao)' : undefined }}>
                      {d < 0 ? `${-d} dia(s) atrasado` : d === 0 ? 'hoje' : `${d} dia(s)`}
                    </b>
                    {data(p.prazo)}
                  </span>
                </Link>
              </li>
            );
          })}
          {!itens.length && <li className="vazio">Nenhum prazo em aberto.</li>}
        </ul>
      </section>
    </>
  );
}
