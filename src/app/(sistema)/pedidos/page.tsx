import Link from 'next/link';
import { contexto } from '@/lib/contexto';
import { supabaseServidor } from '@/lib/supabase';
import { cnpj, data, numero, SITUACAO_PEDIDO, TIPO_PEDIDO, ORIGEM_PEDIDO } from '@/lib/formato';
import { MarcaRisco } from '@/components/Selo';
import type { Risco } from '@/lib/tipos';

export const metadata = { title: 'Pedidos de licença' };

const FILTROS = [
  { k: 'novos', rotulo: 'Novos', situacoes: ['recebida'] },
  { k: 'analise', rotulo: 'Em análise', situacoes: ['em_analise'] },
  { k: 'pendentes', rotulo: 'Aguardando requerente', situacoes: ['pendente'] },
  { k: 'vistoria', rotulo: 'Aguardando vistoria', situacoes: ['vistoria'] },
  { k: 'concluidos', rotulo: 'Concluídos', situacoes: ['deferida', 'indeferida', 'cancelada'] },
];

type Linha = {
  id: string; protocolo: string; origem: string; tipo: string; cnpj: string; razao_social: string; nome_fantasia: string | null;
  bairro: string | null; risco: Risco; situacao: string; recebida_em: string; prazo: string | null; provisoria_ate: string | null;
  estabelecimento_id: string | null;
};

export default async function Pedidos({ searchParams }: { searchParams: Promise<{ f?: string; q?: string }> }) {
  const { f = 'novos', q } = await searchParams;
  const ctx = await contexto();
  const sb = await supabaseServidor();
  const filtro = FILTROS.find((x) => x.k === f) ?? FILTROS[0];

  let consulta = sb.from('solicitacoes')
    .select('id, protocolo, origem, tipo, cnpj, razao_social, nome_fantasia, bairro, risco, situacao, recebida_em, prazo, provisoria_ate, estabelecimento_id')
    .eq('municipio_id', ctx.municipio.id);
  if (q) {
    const t = q.replace(/[%,()]/g, ' ').trim();
    consulta = consulta.or(`protocolo.ilike.%${t}%,razao_social.ilike.%${t}%,nome_fantasia.ilike.%${t}%,cnpj.ilike.%${t.replace(/\W/g, '')}%,protocolo_externo.ilike.%${t}%`);
  } else {
    consulta = consulta.in('situacao', filtro.situacoes);
  }
  const [{ data: lista }, ...contas] = await Promise.all([
    consulta.order('recebida_em', { ascending: filtro.k !== 'concluidos' }).limit(200),
    ...FILTROS.slice(0, 4).map((x) => sb.from('solicitacoes').select('id', { count: 'exact', head: true })
      .eq('municipio_id', ctx.municipio.id).in('situacao', x.situacoes)),
  ]);
  const hoje = new Date().toISOString().slice(0, 10);

  return (
    <>
      <div className="cabeca">
        <div>
          <h1>Pedidos de licença</h1>
          <p className="apoio">
            Pedidos que chegam pelo portal, pelo balcão e pelo Empresa Fácil/REDESIM. Portal público:{' '}
            <Link href={`/portal/${ctx.municipio.slug}`} target="_blank">/portal/{ctx.municipio.slug}</Link>
          </p>
        </div>
        <div className="acoes-visa"><Link href="/pedidos/fluxo" className="botao secundario">Ver fluxograma</Link><Link href="/pedidos/servicos" className="botao secundario">Serviços sanitários</Link><Link href="/pedidos/novo" className="botao">Registrar pedido</Link></div>
      </div>

      <form className="filtros">
        <input name="q" defaultValue={q} className="busca" placeholder="Protocolo, nome, CNPJ ou nº do Empresa Fácil" />
        <button className="botao secundario">Buscar</button>
      </form>
      {!q && (
        <nav className="pilulas" aria-label="Situação" style={{ marginBottom: 18 }}>
          {FILTROS.map((x, i) => (
            <Link key={x.k} href={`/pedidos?f=${x.k}`} aria-current={filtro.k === x.k ? 'true' : undefined}>
              {x.rotulo}{i < 4 && <span>{numero(contas[i]?.count ?? 0)}</span>}
            </Link>
          ))}
        </nav>
      )}

      <section className="bloco">
        <table className="tabela">
          <thead><tr><th>Protocolo</th><th>Estabelecimento</th><th className="so-largo">Risco</th><th>Situação</th><th className="so-largo">Prazo</th></tr></thead>
          <tbody>
            {((lista ?? []) as Linha[]).map((p) => (
              <tr key={p.id}>
                <td>
                  <Link href={`/pedidos/${p.id}`}>{p.protocolo}</Link>
                  <span className="sec">{data(p.recebida_em)} · {ORIGEM_PEDIDO[p.origem]}</span>
                </td>
                <td>
                  {p.nome_fantasia || p.razao_social}
                  <span className="sec">{cnpj(p.cnpj)} · {TIPO_PEDIDO[p.tipo]}{p.bairro && ` · ${p.bairro}`}</span>
                </td>
                <td className="so-largo"><MarcaRisco risco={p.risco} /></td>
                <td>
                  <span className={`etiqueta ${p.situacao === 'deferida' ? 'ok' : p.situacao === 'indeferida' ? 'perigo' : p.situacao === 'pendente' ? 'atencao' : 'info'}`}>
                    {SITUACAO_PEDIDO[p.situacao]}
                  </span>
                  {p.provisoria_ate && p.provisoria_ate >= hoje && ['recebida', 'em_analise', 'pendente', 'vistoria'].includes(p.situacao) && (
                    <span className="sec">provisória até {data(p.provisoria_ate)}</span>
                  )}
                </td>
                <td className="so-largo">
                  {p.prazo && ['recebida', 'em_analise', 'pendente', 'vistoria'].includes(p.situacao)
                    ? <span className={p.prazo < hoje ? 'etiqueta perigo' : undefined}>{data(p.prazo)}</span> : '—'}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
        {!lista?.length && <p className="vazio">Nenhum pedido {q ? 'encontrado' : 'nesta situação'}.</p>}
      </section>
    </>
  );
}
