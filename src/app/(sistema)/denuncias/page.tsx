import Link from 'next/link';
import { contexto } from '@/lib/contexto';
import { supabaseServidor } from '@/lib/supabase';
import { data, numero, SITUACAO_DENUNCIA, CATEGORIA_DENUNCIA, ORIGEM_DENUNCIA } from '@/lib/formato';

export const metadata = { title: 'Denúncias' };

const FILTROS = [
  { k: 'abertas', rotulo: 'Abertas', situacoes: ['aberta'] },
  { k: 'apurando', rotulo: 'Em apuração', situacoes: ['apurando'] },
  { k: 'concluidas', rotulo: 'Concluídas', situacoes: ['procedente', 'improcedente', 'arquivada'] },
];

type Linha = {
  id: string; protocolo: string; origem: string; categoria: string; descricao: string; estabelecimento_informado: string | null;
  local_informado: string | null; bairro: string | null; situacao: string; recebida_em: string; prazo: string | null;
  responsavel_id: string | null; estabelecimento_id: string | null;
};

export default async function Denuncias({ searchParams }: { searchParams: Promise<{ f?: string; minhas?: string }> }) {
  const { f = 'abertas', minhas } = await searchParams;
  const ctx = await contexto();
  const sb = await supabaseServidor();
  const filtro = FILTROS.find((x) => x.k === f) ?? FILTROS[0];
  let q = sb.from('denuncias')
    .select('id, protocolo, origem, categoria, descricao, estabelecimento_informado, local_informado, bairro, situacao, recebida_em, prazo, responsavel_id, estabelecimento_id')
    .eq('municipio_id', ctx.municipio.id).in('situacao', filtro.situacoes);
  if (minhas) q = q.eq('responsavel_id', ctx.usuario.id);
  const [{ data: lista }, { data: equipe }, ...contas] = await Promise.all([
    q.order('recebida_em', { ascending: filtro.k !== 'concluidas' }).limit(200),
    sb.from('membros').select('user_id, nome').eq('municipio_id', ctx.municipio.id),
    ...FILTROS.slice(0, 2).map((x) => sb.from('denuncias').select('id', { count: 'exact', head: true })
      .eq('municipio_id', ctx.municipio.id).in('situacao', x.situacoes)),
  ]);
  const hoje = new Date().toISOString().slice(0, 10);

  return (
    <>
      <div className="cabeca">
        <div>
          <h1>Denúncias</h1>
          <p className="apoio">
            Recebidas pelo portal (<Link href={`/portal/${ctx.municipio.slug}/denuncia`} target="_blank">formulário público</Link>),
            por telefone, no balcão ou pela ouvidoria. Denúncia aberta sobe o estabelecimento na fila de fiscalização.
          </p>
        </div>
        <Link href="/denuncias/nova" className="botao">Registrar denúncia</Link>
      </div>

      <nav className="pilulas" aria-label="Situação" style={{ marginBottom: 18 }}>
        {FILTROS.map((x, i) => (
          <Link key={x.k} href={`/denuncias?f=${x.k}${minhas ? '&minhas=1' : ''}`} aria-current={filtro.k === x.k ? 'true' : undefined}>
            {x.rotulo}{i < 2 && <span>{numero(contas[i]?.count ?? 0)}</span>}
          </Link>
        ))}
        <Link href={`/denuncias?f=${filtro.k}${minhas ? '' : '&minhas=1'}`} aria-current={minhas ? 'true' : undefined}>Só as minhas</Link>
      </nav>

      <section className="bloco">
        <table className="tabela">
          <thead><tr><th>Protocolo</th><th>Denúncia</th><th className="so-largo">Responsável</th><th>Prazo</th></tr></thead>
          <tbody>
            {((lista ?? []) as Linha[]).map((d) => (
              <tr key={d.id}>
                <td>
                  <Link href={`/denuncias/${d.id}`}>{d.protocolo}</Link>
                  <span className="sec">{data(d.recebida_em)} · {ORIGEM_DENUNCIA[d.origem]}</span>
                </td>
                <td>
                  {d.estabelecimento_informado || d.local_informado || 'Local não informado'}
                  <span className="sec">{CATEGORIA_DENUNCIA[d.categoria]}{d.bairro && ` · ${d.bairro}`}</span>
                  <span className="sec">{d.descricao.length > 120 ? d.descricao.slice(0, 120) + '…' : d.descricao}</span>
                </td>
                <td className="so-largo">{equipe?.find((m) => m.user_id === d.responsavel_id)?.nome ?? '—'}</td>
                <td>
                  {['aberta', 'apurando'].includes(d.situacao)
                    ? d.prazo ? <span className={d.prazo < hoje ? 'etiqueta perigo' : undefined}>{data(d.prazo)}</span> : '—'
                    : <span className={`etiqueta ${d.situacao === 'procedente' ? 'ok' : ''}`}>{SITUACAO_DENUNCIA[d.situacao]}</span>}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
        {!lista?.length && <p className="vazio">Nenhuma denúncia nesta situação.</p>}
      </section>
    </>
  );
}
