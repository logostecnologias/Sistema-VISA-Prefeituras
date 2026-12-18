import Link from 'next/link';
import { contexto } from '@/lib/contexto';
import { supabaseServidor } from '@/lib/supabase';
import { nomeDe, numero, endereco } from '@/lib/formato';
import { MarcaRisco, MarcaSituacao } from '@/components/Selo';
import type { Estabelecimento } from '@/lib/tipos';

export const metadata = { title: 'Fila de fiscalização' };

export default async function Fila({ searchParams }: { searchParams: Promise<{ bairro?: string }> }) {
  const { bairro } = await searchParams;
  const ctx = await contexto();
  const sb = await supabaseServidor();

  let q = sb.from('v_estabelecimentos').select('*').eq('municipio_id', ctx.municipio.id)
    .in('situacao', ['sem_alvara', 'vencido']).gt('prioridade', 0);
  if (bairro) q = q.eq('bairro', bairro);
  const [{ data: fila }, { data: todos }] = await Promise.all([
    q.order('prioridade', { ascending: false }).order('dias_irregular', { ascending: false }).limit(200),
    sb.from('v_estabelecimentos').select('bairro').eq('municipio_id', ctx.municipio.id)
      .in('situacao', ['sem_alvara', 'vencido']).gt('prioridade', 0),
  ]);

  const porBairro = new Map<string, number>();
  for (const t of todos ?? []) if (t.bairro) porBairro.set(t.bairro, (porBairro.get(t.bairro) ?? 0) + 1);
  const bairros = [...porBairro.entries()].sort((a, b) => b[1] - a[1]).slice(0, 14);

  return (
    <>
      <div className="cabeca">
        <div>
          <h1>Fila de fiscalização</h1>
          <p className="apoio">
            Estabelecimentos sem alvará válido, do mais urgente para o menos urgente. Pesam o risco da atividade,
            o tempo irregular, denúncias abertas e exigências com prazo vencido.
          </p>
        </div>
      </div>

      {bairros.length > 1 && (
        <nav className="pilulas" aria-label="Filtrar por bairro" style={{ marginBottom: 18 }}>
          <Link href="/fila" aria-current={!bairro ? 'true' : undefined}>Todos os bairros<span>{numero(todos?.length ?? 0)}</span></Link>
          {bairros.map(([b, n]) => (
            <Link key={b} href={`/fila?bairro=${encodeURIComponent(b)}`} aria-current={bairro === b ? 'true' : undefined}>
              {b}<span>{n}</span>
            </Link>
          ))}
        </nav>
      )}

      <section className="bloco">
        <ol className="lista">
          {(fila as Estabelecimento[] | null)?.map((e, i) => (
            <li key={e.id}>
              <Link className="item" href={`/estabelecimentos/${e.id}`}>
                <span className={`posicao${i < 3 ? ' topo' : ''}`}>{i + 1}</span>
                <span>
                  <span className="nome">{nomeDe(e)}</span>
                  <span className="meta" style={{ display: 'block' }}>{endereco(e)}</span>
                  <span className="meta" style={{ display: 'flex', gap: 14, flexWrap: 'wrap', marginTop: 4 }}>
                    <MarcaRisco risco={e.risco} />
                    <MarcaSituacao situacao={e.situacao} />
                    {e.denuncias_abertas > 0 && <span>{e.denuncias_abertas} denúncia(s) aberta(s)</span>}
                  </span>
                </span>
                <span className="lado"><b>{numero(e.dias_irregular)} dias</b>irregular</span>
              </Link>
            </li>
          ))}
          {!fila?.length && <li className="vazio">Nenhum estabelecimento irregular{bairro ? ` em ${bairro}` : ''}.</li>}
        </ol>
      </section>
    </>
  );
}
