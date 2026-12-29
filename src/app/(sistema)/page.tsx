import { ProjecaoMunicipal } from '@/components/ProjecaoMunicipal';
import { ProjecaoSaoMateus } from '@/components/ProjecaoSaoMateus';
import Link from 'next/link';
import { contexto } from '@/lib/contexto';
import { supabaseServidor } from '@/lib/supabase';
import { numero, nomeDe, data, diasAte } from '@/lib/formato';
import { MarcaRisco, MarcaSituacao } from '@/components/Selo';
import type { Estabelecimento } from '@/lib/tipos';

export const metadata = { title: 'Panorama' };

type Panorama = {
  empresas_ativas: number; sujeitas: number; em_dia: number; vencendo: number; vencidas: number; sem_alvara: number; provisorios?: number;
  risco_alto: number; risco_medio: number; risco_baixo: number; denuncias_abertas: number;
};

export default async function PanoramaPagina() {
  const ctx = await contexto();
  const sb = await supabaseServidor();
  const m = ctx.municipio.id;

  const [{ data: pan }, { data: fila }, { data: vencendo }, { data: imp }, { data: receita }] = await Promise.all([
    sb.from('v_panorama').select('*').eq('municipio_id', m).maybeSingle<Panorama>(),
    sb.from('v_estabelecimentos').select('*').eq('municipio_id', m).in('situacao', ['sem_alvara', 'vencido'])
      .order('prioridade', { ascending: false }).order('dias_irregular', { ascending: false }).limit(7),
    sb.from('v_estabelecimentos').select('*').eq('municipio_id', m).eq('situacao', 'vencendo')
      .order('valida_ate').limit(7),
    sb.from('importacoes').select('referencia, concluida_em, novos').eq('municipio_id', m).neq('fonte','planilha')
      .not('concluida_em', 'is', null).order('concluida_em', { ascending: false }).limit(1).maybeSingle(),
    ctx.municipio.slug === 'saomateus' ? { data: null } : sb.rpc('receita_estimada', { p_municipio: m }),
  ]);

  if (!pan || pan.empresas_ativas === 0) {
    return (
      <>
        <div className="cabeca"><h1>Panorama de {ctx.municipio.nome}</h1></div>
        {ctx.municipio.slug === 'saomateus' ? <ProjecaoSaoMateus /> : <ProjecaoMunicipal nome={ctx.municipio.nome} receita={receita} />}
        <div className="bloco vazio">
          <h2 style={{ marginBottom: 8 }}>O cadastro do município ainda está vazio</h2>
          <p>
            A importação da base da Receita Federal traz todas as empresas de {ctx.municipio.nome} e separa as que
            precisam de alvará sanitário. Ela roda uma vez por mês, assim que a Receita publica a base nova.
          </p>
        </div>
      </>
    );
  }

  const irregulares = pan.vencidas + pan.sem_alvara;
  const partes = [
    { k: 'em_dia', n: pan.em_dia, rotulo: 'em dia' },
    { k: 'vencendo', n: pan.vencendo, rotulo: 'vencendo' },
    { k: 'vencido', n: pan.vencidas, rotulo: 'vencidos' },
    { k: 'provisorio', n: pan.provisorios ?? 0, rotulo: 'com licença provisória' },
    { k: 'sem_alvara', n: pan.sem_alvara, rotulo: 'nunca tiveram alvará' },
  ].filter((p) => p.k !== 'provisorio' || p.n > 0);

  return (
    <>
      <div className="acoes-visa" style={{marginBottom:22}}>{['cururupu','demonstracao'].includes(ctx.municipio.slug)&&<a className="botao secundario" href="/apresentacao.html" target="_blank" rel="noopener">Demonstração guiada</a>}{ctx.municipio.slug==='cururupu'&&<Link className="botao" href="/taxas/simulador">Simular taxas de Cururupu</Link>}<Link className="botao secundario" href="/veiculos">Consultar frota</Link><Link className="botao secundario" href="/pedidos/servicos">Serviços sanitários</Link></div>
      {ctx.municipio.slug === 'saomateus' ? <ProjecaoSaoMateus /> : <ProjecaoMunicipal nome={ctx.municipio.nome} receita={receita} />}
      <section className="panorama" aria-label="Situação do município">
        <p className="frase">
          <span className="fraco">De {numero(pan.empresas_ativas)} empresas ativas em {ctx.municipio.nome}, </span>
          {numero(pan.sujeitas)} precisam de alvará sanitário.{' '}
          {irregulares > 0
            ? <span className="destaque">{numero(irregulares)} estão sem alvará válido.</span>
            : <span>Todas estão em dia.</span>}
        </p>

        <div className="barra">
          <div className="faixa" role="img"
            aria-label={partes.map((p) => `${p.n} ${p.rotulo}`).join(', ')}>
            {partes.filter((p) => p.n > 0).map((p) => (
              <span key={p.k} className={`c-${p.k}`} style={{ flexGrow: p.n }} />
            ))}
          </div>
          <div className="legenda">
            {partes.map((p) => (
              <Link key={p.k} href={`/estabelecimentos?situacao=${p.k}`}>
                <i className={`c-${p.k}`} /> <b>{numero(p.n)}</b> {p.rotulo}
              </Link>
            ))}
          </div>
        </div>
      </section>

      <div className="grade-2">
        <section className="bloco">
          <header>
            <div>
              <h2>Fiscalizar primeiro</h2>
              <p>Ordenado por risco da atividade, tempo sem alvará e denúncias abertas.</p>
            </div>
            <Link href="/fila" className="pequeno">Fila completa</Link>
          </header>
          <ol className="lista">
            {(fila as Estabelecimento[] | null)?.map((e, i) => (
              <li key={e.id}>
                <Link className="item" href={`/estabelecimentos/${e.id}`}>
                  <span className={`posicao${i < 3 ? ' topo' : ''}`}>{i + 1}</span>
                  <span>
                    <span className="nome">{nomeDe(e)}</span>
                    <span className="meta" style={{ display: 'flex', gap: 14, flexWrap: 'wrap', marginTop: 2 }}>
                      <MarcaRisco risco={e.risco} />
                      <MarcaSituacao situacao={e.situacao} />
                      {e.denuncias_abertas > 0 && <span>{e.denuncias_abertas} denúncia(s)</span>}
                    </span>
                  </span>
                  <span className="lado">
                    <b>{e.dias_irregular > 0 ? `${numero(e.dias_irregular)} dias` : '—'}</b>irregular
                  </span>
                </Link>
              </li>
            ))}
            {!fila?.length && <li className="vazio">Nenhum estabelecimento irregular. A fila está vazia.</li>}
          </ol>
        </section>

        <div style={{ display: 'grid', gap: 20 }}>
          <section className="bloco">
            <header>
              <div>
                <h2>Vencem nos próximos {ctx.municipio.dias_aviso_vencimento} dias</h2>
                <p>Avise o responsável para pedir a renovação.</p>
              </div>
            </header>
            <ul className="lista">
              {(vencendo as Estabelecimento[] | null)?.map((e) => (
                <li key={e.id}>
                  <Link className="item" href={`/estabelecimentos/${e.id}`} style={{ gridTemplateColumns: '1fr auto' }}>
                    <span>
                      <span className="nome">{nomeDe(e)}</span>
                      <span className="meta" style={{ display: 'block' }}>vence em {data(e.valida_ate)}</span>
                    </span>
                    <span className="lado"><b>{diasAte(e.valida_ate!)}</b>dias</span>
                  </Link>
                </li>
              ))}
              {!vencendo?.length && <li className="vazio">Nenhum alvará vence nesse período.</li>}
            </ul>
          </section>

          <section className="bloco">
            <header><div><h2>Risco das atividades sujeitas</h2></div></header>
            <div className="corpo">
              <dl className="dados" style={{ gridTemplateColumns: '1fr auto' }}>
                <dt><MarcaRisco risco="alto" /></dt><dd className="valor">{numero(pan.risco_alto)}</dd>
                <dt><MarcaRisco risco="medio" /></dt><dd className="valor">{numero(pan.risco_medio)}</dd>
                <dt><MarcaRisco risco="baixo" /></dt><dd className="valor">{numero(pan.risco_baixo)}</dd>
              </dl>
              {imp && (
                <p className="pequeno mudo" style={{ marginTop: 16 }}>
                  Cadastro atualizado com a base da Receita Federal de {imp.referencia} ({numero(imp.novos)} empresas novas).
                </p>
              )}
            </div>
          </section>
        </div>
      </div>
    </>
  );
}
