import { contexto, pode } from '@/lib/contexto';
import { supabaseServidor } from '@/lib/supabase';
import { FormAcao, type Campo } from '@/components/FormAcao';
import { Importacao } from './Importacao';
import { configurar } from './acoes';
import { modelos } from '@/lib/planilhas';
import { data } from '@/lib/formato';
import Link from 'next/link';

export default async function Gestao() {
  const { municipio: m, papel } = await contexto();
  const sb = await supabaseServidor();
  const { data: lotes } = await sb
    .from('importacoes')
    .select('id,referencia,atualizados,concluida_em')
    .eq('municipio_id', m.id)
    .eq('fonte', 'planilha')
    .order('concluida_em', { ascending: false })
    .limit(8);
  const cfg = m as unknown as Record<string, unknown>;
  const campos: Campo[] = Object.entries({
    portal_ativo: 'Portal público',
    ...('servicos_ativos' in m ? {servicos_ativos: 'Serviços sanitários no portal'} : {}),
    provisoria_medio_risco: 'Provisória para médio risco',
    provisoria_dias: 'Provisória em dias (30 a 365)',
    validade_alvara_meses: 'Validade em meses (1 a 120)',
    dias_aviso_vencimento: 'Aviso em dias (1 a 365)',
    prazo_analise_dias: 'Análise em dias (1 a 180)',
    prazo_denuncia_dias: 'Denúncias em dias (1 a 180)',
    prazo_defesa_dias: 'Defesa em dias (1 a 90)',
    vencimento_dias: 'Pagamento em dias (1 a 365)',
    responsavel_nome: 'Responsável',
    responsavel_cargo: 'Cargo',
    contato_publico: 'Contato público',
    sistema_arrecadacao: 'Sistema de arrecadação',
  }).map(([nome, rotulo]) => {
    const val = cfg[nome];
    return typeof val === 'boolean'
      ? {
          nome,
          rotulo,
          tipo: 'opcoes',
          opcoes: [
            ['sim', 'Ativo'],
            ['nao', 'Inativo'],
          ],
          padrao: val ? 'sim' : 'nao',
        }
      : {
          nome,
          rotulo,
          padrao: String(val ?? ''),
          tipo: typeof val === 'number' ? 'numero' : 'texto',
          obrigatorio: typeof val === 'number',
        };
  });
  return (
    <div className="visa-relatorio">
      <h1>Gestão de {m.nome}</h1>
      <div className="acoes-visa">
        <Link href="/veiculos">Frota</Link>
        <Link href="/cobranca">Arrecadação</Link>
        <Link href="/taxas">Taxas</Link>
        <Link href={'/portal/' + m.slug}>Portal</Link>
      </div>
      {pode.configurar(papel) ? (
        <div className="grade-2">
          <div className="visa-relatorio">
            <section className="bloco visa-caixa">
              <h2>Importar cadastros</h2>
              <Importacao municipio={m.id} modelos={modelos} />
            </section>
            <section className="bloco visa-caixa">
              <h2>Últimos lotes</h2>
              {lotes?.map((l) => (
                <p key={l.id}>
                  {data(l.concluida_em)} · {l.referencia} · {l.atualizados} alterações
                </p>
              ))}
              {!lotes?.length && <p>Nenhuma planilha importada.</p>}
            </section>
          </div>
          {papel === 'admin' && (
            <section className="bloco visa-caixa">
              <h2>Parâmetros municipais</h2>
              <FormAcao
                acao={configurar}
                campos={campos}
                ocultos={{ municipio: m.id }}
                botao="Salvar parâmetros"
              />
            </section>
          )}
        </div>
      ) : (
        <p>Importação restrita à coordenação e à administração.</p>
      )}
    </div>
  );
}
