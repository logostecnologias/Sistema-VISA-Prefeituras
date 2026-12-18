import { notFound } from 'next/navigation';
import { prefeituraDoPortal } from '@/lib/servico';
import { supabaseServidor } from '@/lib/supabase';
import { cnpj, data } from '@/lib/formato';
import { qrSvg, urlBase } from '@/lib/qr';
import { Brasao } from '@/components/Brasao';
import { Selo } from '@/components/Selo';
import { BotaoImprimir } from '@/app/alvara/[id]/BotaoImprimir';

export const metadata = { title: 'Licença sanitária provisória', robots: { index: false } };

export type Provisoria = {
  valido: boolean; situacao: 'vigente' | 'vencida' | 'cancelada' | 'substituida'; protocolo: string; provisoria_ate: string;
  concedida_em: string; estabelecimento: string; cnpj: string; municipio: string; uf: string; orgao: string;
};

export default async function LicencaProvisoria({ params }: { params: Promise<{ slug: string; codigo: string }> }) {
  const { slug, codigo } = await params;
  const pref = await prefeituraDoPortal(slug);
  if (!pref) notFound();
  const sb = await supabaseServidor();
  const { data: linhas } = await sb.rpc('verificar_provisoria', { p_codigo: decodeURIComponent(codigo) });
  const p = (linhas as Provisoria[] | null)?.[0];
  if (!p || p.municipio !== pref.nome) notFound();
  const link = `${await urlBase()}/verificar/${decodeURIComponent(codigo).toUpperCase()}`;
  const qr = await qrSvg(link);

  return (
    <div className="documento-tela">
      <div className="barra-acoes"><span /><BotaoImprimir /></div>
      <article className={`folha${p.valido ? '' : ' cancelada'}`}>
        <div className="topo">
          <Brasao url={pref.brasao_url} nome={pref.nome} tamanho={56} />
          <div style={{ flex: 1 }}>
            <div className="ente">Prefeitura Municipal de {pref.nome} - {pref.uf}</div>
            <div className="orgao">{pref.secretaria_nome ? `${pref.secretaria_nome}, ` : ''}{pref.orgao_nome}</div>
          </div>
        </div>
        <h1>Licença Sanitária Provisória</h1>
        <p className="num">Protocolo {p.protocolo}</p>
        <Selo situacao={p.valido ? 'provisorio' : 'encerrado'} municipio={pref.nome} uf={pref.uf} detalhe={`até ${data(p.provisoria_ate)}`} />
        <p className="titular">{p.estabelecimento}</p>
        <p className="mudo">CNPJ {cnpj(p.cnpj)}</p>
        <p className="texto">
          Licença concedida com base na autodeclaração do responsável legal, para atividade classificada como de médio
          risco sanitário (Lei nº 13.874/2019, art. 3º; Resolução CGSIM nº 51/2019; Resolução CIB/MA nº 88/2020).
          Autoriza o funcionamento até a vistoria e a decisão final do pedido, e pode ser cancelada se a fiscalização
          constatar que as condições declaradas não correspondem à realidade.
        </p>
        <div className="validade">
          <div><span className="mudo pequeno">Concedida em</span><b>{data(p.concedida_em)}</b></div>
          <div><span className="mudo pequeno">Válida até</span><b>{data(p.provisoria_ate)}</b></div>
          {!p.valido && <div><span className="mudo pequeno">Situação</span><b>{p.situacao === 'substituida' ? 'Substituída pelo alvará' : p.situacao === 'vencida' ? 'Vencida' : 'Cancelada'}</b></div>}
        </div>
        <div className="rodape">
          <div className="qr">
            <span dangerouslySetInnerHTML={{ __html: qr }} />
            <span>
              Confira a validade em<br />{link.replace(/^https?:\/\//, '').replace(/\/verificar\/.*/, '/verificar')}
              <br />com o código <b>{decodeURIComponent(codigo).toUpperCase()}</b>
            </span>
          </div>
        </div>
      </article>
    </div>
  );
}
