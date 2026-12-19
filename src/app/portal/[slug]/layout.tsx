import Link from 'next/link';
import { notFound } from 'next/navigation';
import { prefeituraDoPortal } from '@/lib/servico';
import { Brasao } from '@/components/Brasao';
import { LogosAssinatura } from '@/components/LogosAssinatura';
import { NavPortal } from './NavPortal';

export async function generateMetadata({ params }: { params: Promise<{ slug: string }> }) {
  const pref = await prefeituraDoPortal((await params).slug);
  return { title: { default: pref ? `Portal da Vigilância Sanitária de ${pref.nome}` : 'Portal', template: `%s | Vigilância Sanitária${pref ? ` de ${pref.nome}` : ''}` } };
}

export default async function LayoutPortal({ children, params }: { children: React.ReactNode; params: Promise<{ slug: string }> }) {
  const { slug } = await params;
  const pref = await prefeituraDoPortal(slug);
  if (!pref) notFound();
  return (
    <div className="portal">
      <header className="portal-topo">
        <div className="dentro">
          <Link href={`/portal/${slug}`} className="ente">
            <Brasao url={pref.brasao_url} nome={pref.nome} tamanho={46} />
            <span>
              <span>Prefeitura Municipal de {pref.nome} - {pref.uf}</span>
              <strong>{pref.orgao_nome}</strong>
            </span>
          </Link>
          <NavPortal servicos={pref.servicos_ativos} slug={slug} />
        </div>
        <div className="portal-faixa" />
      </header>
      <main className="portal-corpo">{children}</main>
      <footer className="portal-rodape">
        <div className="dentro">
          <strong>{pref.secretaria_nome ? `${pref.secretaria_nome}, ` : ''}{pref.orgao_nome} de {pref.nome} - {pref.uf}</strong>
          {pref.contato_publico && <span style={{ whiteSpace: 'pre-line' }}>{pref.contato_publico}</span>}
          <span>
            Atividades de baixo risco são dispensadas de licença sanitária (Lei Federal nº 13.874/2019). Atividades de
            competência estadual são licenciadas pela SUVISA/SES-MA, pelo portal Empresa Fácil.
          </span>
          <LogosAssinatura />
        </div>
      </footer>
    </div>
  );
}
