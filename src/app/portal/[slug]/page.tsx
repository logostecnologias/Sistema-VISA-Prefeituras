import Link from 'next/link';
import { notFound } from 'next/navigation';
import { prefeituraDoPortal } from '@/lib/servico';

export default async function InicioPortal({ params }: { params: Promise<{ slug: string }> }) {
  const { slug } = await params;
  const pref = await prefeituraDoPortal(slug);
  if (!pref) notFound();
  const base = `/portal/${slug}`;
  return (
    <>
      <section className="portal-abertura">
        <h1>Licença sanitária e denúncias, pela internet.</h1>
        <p>
          Peça ou renove a licença sanitária do seu estabelecimento em {pref.nome}, acompanhe o andamento pelo protocolo
          e avise a Vigilância Sanitária sobre problemas que colocam a saúde em risco.
        </p>
      </section>

      <div className="cartoes">
        {slug==='cururupu'&&<Link className="cartao" href={base+'/servicos'}><h2>Serviços sanitários</h2><p>Peça uma vistoria, certidão, segunda via, serviço de transporte ou alteração cadastral.</p><span className="seta">Pedir ou consultar serviço →</span></Link>}
        <Link className="cartao principal" href={`${base}/licenca`}>
          <h2>Pedir ou renovar licença sanitária</h2>
          <p>
            Informe o CNPJ, responda às perguntas sobre a atividade e envie os documentos.
            {pref.provisoria_medio_risco && ' Atividades de médio risco recebem licença provisória na hora.'}
          </p>
          <span className="seta">Começar o pedido →</span>
        </Link>
        <Link className="cartao" href={`${base}/denuncia`}>
          <h2>Fazer uma denúncia</h2>
          <p>Alimento estragado, falta de higiene, água suja, lixo, ratos. Pode ser anônima.</p>
          <span className="seta">Denunciar →</span>
        </Link>
        <Link className="cartao" href={`${base}/acompanhar`}>
          <h2>Acompanhar protocolo</h2>
          <p>Veja o andamento do pedido ou da denúncia e envie documentos que faltaram.</p>
          <span className="seta">Acompanhar →</span>
        </Link>
        <Link className="cartao" href="/verificar">
          <h2>Verificar alvará</h2>
          <p>Confira se um alvará sanitário ou uma licença provisória é autêntico e está válido.</p>
          <span className="seta">Verificar →</span>
        </Link>
      </div>

      <section className="bloco" style={{ marginTop: 28 }}>
        <header><h2>Quem precisa de licença sanitária</h2></header>
        <div className="corpo" style={{ display: 'grid', gap: 10, maxWidth: '75ch' }}>
          <p>
            O risco sanitário de cada atividade segue a Resolução CIB/MA nº 88/2020. O sistema classifica as
            atividades do seu CNPJ automaticamente quando você começa o pedido.
          </p>
          <p><strong>Baixo risco:</strong> dispensado de licença sanitária. Continua sujeito à fiscalização.</p>
          <p>
            <strong>Médio risco:</strong> {pref.provisoria_medio_risco
              ? `licença provisória emitida na hora, com a sua declaração de que cumpre as normas sanitárias. Ela vale por até ${pref.provisoria_dias} dias, até a vistoria e a emissão do alvará.`
              : 'licença emitida depois da análise dos documentos e da vistoria.'}
          </p>
          <p><strong>Alto risco:</strong> análise dos documentos e vistoria antes da emissão do alvará.</p>
          <p>
            <strong>Competência estadual:</strong> algumas atividades, como parte das indústrias e dos serviços de
            saúde de maior complexidade, são licenciadas pela SUVISA/SES-MA no portal Empresa Fácil.
          </p>
        </div>
      </section>
    </>
  );
}
