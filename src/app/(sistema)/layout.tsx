import Link from 'next/link';
import { contexto } from '@/lib/contexto';
import { supabaseServidor } from '@/lib/supabase';
import { Navegacao, Abas } from '@/components/Navegacao';
import { TrocaMunicipio } from '@/components/TrocaMunicipio';
import { Brasao } from '@/components/Brasao';
import { LogosAssinatura } from '@/components/LogosAssinatura';
import { sair } from '../acoes';

const PAPEL = { admin: 'Administração', coordenacao: 'Coordenação', fiscal: 'Fiscal', atendimento: 'Atendimento' };

export default async function Sistema({ children }: { children: React.ReactNode }) {
  const ctx = await contexto();
  const m = ctx.municipio;
  const hoje = new Intl.DateTimeFormat('pt-BR', { dateStyle: 'full', timeZone: 'America/Sao_Paulo' }).format(new Date());
  const sb = await supabaseServidor();
  const m0 = ctx.municipio.id;
  const hojeIso = new Date().toISOString().slice(0, 10);
  const [fila, pedidos, denuncias, prazos] = await Promise.all([
    sb.from('v_estabelecimentos').select('id', { count: 'exact', head: true })
      .eq('municipio_id', m0).in('situacao', ['sem_alvara', 'vencido']).gt('prioridade', 0),
    sb.from('solicitacoes').select('id', { count: 'exact', head: true }).eq('municipio_id', m0).eq('situacao', 'recebida'),
    sb.from('denuncias').select('id', { count: 'exact', head: true }).eq('municipio_id', m0).eq('situacao', 'aberta'),
    sb.from('v_prazos').select('id', { count: 'exact', head: true }).eq('municipio_id', m0).lt('prazo', hojeIso),
  ]);
  const contagens = { fila: fila.count ?? 0, pedidos: pedidos.count ?? 0, denuncias: denuncias.count ?? 0, prazos: prazos.count ?? 0 };

  return (
    <div className="app">
      <aside className="lateral">
        <div className="marca">
          <div className="ente">
            <Brasao url={m.brasao_url} nome={m.nome} />
            <div>
              <div className="prefeitura">Prefeitura Municipal de</div>
              <div className="cidade" style={m.nome.length > 11 ? { fontSize: m.nome.length > 16 ? '1.1rem' : '1.3rem' } : undefined}>{m.nome}</div>
            </div>
          </div>
          <div className="orgao">
            {m.secretaria_nome && <span>{m.secretaria_nome}</span>}
            <span>{m.orgao_nome}</span>
          </div>
          {ctx.municipios.length > 1 && <TrocaMunicipio atual={m.id} municipios={ctx.municipios} />}
        </div>
        <Navegacao contagens={contagens} />
        <div className="usuario">
          <strong>{ctx.nome}</strong>
          {PAPEL[ctx.papel]}
          <form action={sair}><button>Sair do sistema</button></form>
          <LogosAssinatura escuro />
        </div>
      </aside>
      <div className="coluna">
        <header className="faixa-inst">
          <span>Sistema de Vigilância Sanitária Municipal</span>
          <span className="data">{hoje}</span>
        </header>
        <main className="principal">{children}</main>
        <footer className="rodape-inst">
          <div className="quem">
            <Brasao url={m.brasao_url} nome={m.nome} tamanho={32} />
            <div>
              <strong>Prefeitura Municipal de {m.nome} - {m.uf}</strong>
              <span>{m.secretaria_nome ? `${m.secretaria_nome}, ` : ''}{m.orgao_nome}</span>
            </div>
          </div>
          <p>
            Ações de vigilância sanitária com base na Lei Federal nº 9.782/1999, que define o Sistema Nacional de
            Vigilância Sanitária, e na legislação sanitária municipal. Cadastro de empresas a partir da base pública
            do CNPJ da Receita Federal.
          </p>
          <p>Qualquer pessoa pode conferir a validade de um alvará em <Link href="/verificar">consulta pública de alvarás</Link>.</p>
          <LogosAssinatura />
        </footer>
      </div>
      <Abas />
    </div>
  );
}
