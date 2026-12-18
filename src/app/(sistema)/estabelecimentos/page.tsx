import Link from 'next/link';
import { contexto } from '@/lib/contexto';
import { supabaseServidor } from '@/lib/supabase';
import { cnpj, nomeDe, numero, data, endereco } from '@/lib/formato';
import { MarcaRisco, MarcaSituacao } from '@/components/Selo';
import type { Estabelecimento } from '@/lib/tipos';

export const metadata = { title: 'Estabelecimentos' };

const POR_PAGINA = 50;

const FILTROS: { k: string; rotulo: string; situacoes: string[] | null }[] = [
  { k: 'sujeitos', rotulo: 'Precisam de alvará', situacoes: ['em_dia', 'vencendo', 'vencido', 'provisorio', 'sem_alvara'] },
  { k: 'sem_alvara', rotulo: 'Sem alvará', situacoes: ['sem_alvara'] },
  { k: 'vencido', rotulo: 'Vencidos', situacoes: ['vencido'] },
  { k: 'provisorio', rotulo: 'Provisórios', situacoes: ['provisorio'] },
  { k: 'vencendo', rotulo: 'Vencendo', situacoes: ['vencendo'] },
  { k: 'em_dia', rotulo: 'Em dia', situacoes: ['em_dia'] },
  { k: 'estadual', rotulo: 'Competência estadual', situacoes: ['estadual'] },
  { k: 'nao_sujeito', rotulo: 'Não sujeitos', situacoes: ['nao_sujeito'] },
  { k: 'encerrado', rotulo: 'Encerrados', situacoes: ['encerrado'] },
  { k: 'todos', rotulo: 'Todos', situacoes: null },
];

type Busca = { q?: string; situacao?: string; risco?: string; p?: string };

export default async function Estabelecimentos({ searchParams }: { searchParams: Promise<Busca> }) {
  const sp = await searchParams;
  const ctx = await contexto();
  const sb = await supabaseServidor();
  const filtro = FILTROS.find((f) => f.k === sp.situacao) ?? FILTROS[0];
  const pagina = Math.max(1, Number(sp.p) || 1);
  const q = (sp.q ?? '').trim().replace(/[,()%*]/g, ' ').slice(0, 80);

  let consulta = sb.from('v_estabelecimentos').select('*', { count: 'exact' }).eq('municipio_id', ctx.municipio.id);
  if (filtro.situacoes) consulta = consulta.in('situacao', filtro.situacoes);
  if (sp.risco && ['alto', 'medio', 'baixo'].includes(sp.risco)) consulta = consulta.eq('risco', sp.risco);
  if (q) {
    const digitos = q.replace(/\D/g, '');
    const termos = [`nome_fantasia.ilike.*${q}*`, `razao_social.ilike.*${q}*`, `bairro.ilike.*${q}*`];
    if (digitos.length >= 3) termos.push(`cnpj.like.*${digitos}*`);
    consulta = consulta.or(termos.join(','));
  }
  const { data: linhas, count } = await consulta
    .order('prioridade', { ascending: false })
    .order('nome_fantasia', { ascending: true, nullsFirst: false })
    .range((pagina - 1) * POR_PAGINA, pagina * POR_PAGINA - 1);

  // contagens para as pílulas
  const contagens = await Promise.all(
    FILTROS.map(async (f) => {
      let c = sb.from('v_estabelecimentos').select('id', { count: 'exact', head: true }).eq('municipio_id', ctx.municipio.id);
      if (f.situacoes) c = c.in('situacao', f.situacoes);
      return (await c).count ?? 0;
    }),
  );

  const link = (mudar: Partial<Busca>) => {
    const p = new URLSearchParams();
    const final = { q: sp.q, situacao: filtro.k, risco: sp.risco, ...mudar };
    for (const [k, v] of Object.entries(final)) if (v && !(k === 'situacao' && v === 'sujeitos')) p.set(k, String(v));
    const s = p.toString();
    return `/estabelecimentos${s ? '?' + s : ''}`;
  };
  const total = count ?? 0;
  const paginas = Math.ceil(total / POR_PAGINA);

  return (
    <>
      <div className="cabeca">
        <div>
          <h1>Estabelecimentos</h1>
          <p className="apoio">
            Empresas de {ctx.municipio.nome} pela base da Receita Federal, mais as cadastradas pela equipe.
            A necessidade de alvará vem da atividade (CNAE) de cada uma.
          </p>
        </div>
      </div>

      <form className="filtros" role="search">
        <label className="sr-only" htmlFor="q">Buscar</label>
        <input id="q" className="busca" name="q" defaultValue={sp.q} placeholder="Nome, CNPJ ou bairro" />
        {filtro.k !== 'sujeitos' && <input type="hidden" name="situacao" value={filtro.k} />}
        <label className="sr-only" htmlFor="risco">Risco</label>
        <select id="risco" name="risco" defaultValue={sp.risco ?? ''} className="busca" style={{ flex: '0 0 auto' }}>
          <option value="">Qualquer risco</option>
          <option value="alto">Risco alto</option>
          <option value="medio">Risco médio</option>
          <option value="baixo">Risco baixo</option>
        </select>
        <button className="botao secundario">Buscar</button>
      </form>

      <nav className="pilulas" aria-label="Filtrar por situação" style={{ marginBottom: 18 }}>
        {FILTROS.map((f, i) => (
          <Link key={f.k} href={link({ situacao: f.k, p: undefined })} aria-current={f.k === filtro.k ? 'true' : undefined}>
            {f.rotulo}<span>{numero(contagens[i])}</span>
          </Link>
        ))}
      </nav>

      <section className="bloco">
        <table className="tabela">
          <thead>
            <tr>
              <th>Estabelecimento</th>
              <th className="so-largo">Atividade</th>
              <th className="so-largo">Alvará</th>
              <th>Situação</th>
            </tr>
          </thead>
          <tbody>
            {(linhas as Estabelecimento[] | null)?.map((e) => (
              <tr key={e.id}>
                <td>
                  <Link href={`/estabelecimentos/${e.id}`}>{nomeDe(e)}</Link>
                  <span className="sec">{cnpj(e.cnpj)}{endereco(e) && ` · ${endereco(e)}`}</span>
                </td>
                <td className="so-largo"><MarcaRisco risco={e.risco} /></td>
                <td className="so-largo">
                  {e.valida_ate
                    ? <>Nº {e.alvara_numero}/{e.alvara_ano}<span className="sec">até {data(e.valida_ate)}</span></>
                    : <span className="mudo">—</span>}
                </td>
                <td><MarcaSituacao situacao={e.situacao} /></td>
              </tr>
            ))}
          </tbody>
        </table>
        {!linhas?.length && (
          <p className="vazio">
            {q ? `Nada encontrado para “${q}”. Confira o nome ou busque só pelos números do CNPJ.` : 'Nenhum estabelecimento nesta situação.'}
          </p>
        )}
        {paginas > 1 && (
          <div className="paginacao">
            <span>{numero(total)} estabelecimentos · página {pagina} de {paginas}</span>
            <span style={{ display: 'flex', gap: 8 }}>
              {pagina > 1 && <Link className="botao secundario" href={link({ p: String(pagina - 1) })}>Anterior</Link>}
              {pagina < paginas && <Link className="botao secundario" href={link({ p: String(pagina + 1) })}>Próxima</Link>}
            </span>
          </div>
        )}
      </section>
    </>
  );
}
