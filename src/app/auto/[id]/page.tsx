import Link from 'next/link';
import { notFound } from 'next/navigation';
import { contexto, pode } from '@/lib/contexto';
import { supabaseServidor } from '@/lib/supabase';
import { cnpj, data, dataHora, reais, TIPO_AUTO, SITUACAO_AUTO } from '@/lib/formato';
import { Brasao } from '@/components/Brasao';
import { FormAcao } from '@/components/FormAcao';
import { andamentoAuto } from '@/app/acoes-gestao';
import { BotaoImprimir } from '@/app/alvara/[id]/BotaoImprimir';

export const metadata = { title: 'Auto sanitário' };

const TEXTO: Record<string, (prazo: string, defesa: string) => string> = {
  notificacao: (p) => `Fica o responsável NOTIFICADO a cumprir as exigências abaixo${p ? ` até ${p}` : ''}, sob pena de autuação e demais sanções da legislação sanitária.`,
  infracao: (_, d) => `Fica o autuado ciente de que poderá apresentar defesa ou impugnação por escrito à autoridade sanitária${d ? ` até ${d}` : ''}, nos termos do art. 22 da Lei nº 6.437/1977.`,
  interdicao: (p) => `Fica INTERDITADO o estabelecimento, equipamento ou produto descrito abaixo${p ? `, até ${p} ou` : ''} até o cumprimento das exigências, sendo vedado seu uso ou funcionamento.`,
  apreensao: () => 'Ficam APREENDIDOS os produtos relacionados abaixo, que permanecem sob a guarda indicada ou são inutilizados conforme descrito.',
};

export default async function Auto({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const ctx = await contexto();
  const sb = await supabaseServidor();
  const { data: a } = await sb.from('autos').select('*, municipios(*)').eq('id', id).eq('municipio_id', ctx.municipio.id).maybeSingle();
  if (!a) notFound();
  const m = a.municipios;
  const { data: fiscal } = a.lavrado_por
    ? await sb.from('membros').select('nome, matricula').eq('user_id', a.lavrado_por).eq('municipio_id', a.municipio_id).maybeSingle()
    : { data: null };
  const t = TIPO_AUTO[a.tipo];
  const aberto = ['em_aberto', 'defesa', 'penalidade', 'descumprido'].includes(a.situacao);

  return (
    <div className="documento-tela">
      <div className="barra-acoes">
        <Link href={a.estabelecimento_id ? `/estabelecimentos/${a.estabelecimento_id}` : '/prazos'} className="botao secundario">Voltar</Link>
        <span className="acoes-linha">
          {aberto && pode.fiscalizar(ctx.papel) && (
            <FormAcao acao={andamentoAuto} ocultos={{ id }} abrir="Registrar andamento" botao="Salvar"
              campos={[
                { nome: 'situacao', rotulo: 'Situação', tipo: 'opcoes', obrigatorio: true, padrao: a.situacao,
                  opcoes: (a.tipo === 'infracao'
                    ? ['em_aberto', 'defesa', 'penalidade', 'arquivado', 'cancelado']
                    : ['em_aberto', 'cumprido', 'descumprido', 'cancelado']).map((s) => [s, SITUACAO_AUTO[s]] as [string, string]) },
                ...(a.tipo === 'infracao' ? [
                  { nome: 'penalidade', rotulo: 'Penalidade aplicada', padrao: a.penalidade ?? undefined },
                  { nome: 'valor_multa', rotulo: 'Valor da multa (R$)', tipo: 'numero' as const },
                ] : []),
                { nome: 'motivo', rotulo: 'Observação (obrigatória para cancelar)', tipo: 'area' },
              ]} />
          )}
          <BotaoImprimir />
        </span>
      </div>

      <article className={`folha${a.situacao === 'cancelado' ? ' cancelada' : ''}`}>
        <div className="topo">
          <Brasao url={m.brasao_url} nome={m.nome} tamanho={56} />
          <div style={{ flex: 1 }}>
            <div className="ente">Prefeitura Municipal de {m.nome} - {m.uf}</div>
            <div className="orgao">{m.secretaria_nome ? `${m.secretaria_nome}, ` : ''}{m.orgao_nome}</div>
          </div>
        </div>
        <h1 style={{ fontSize: '2rem' }}>{t?.titulo ?? 'Auto'}</h1>
        <p className="num">Nº {a.numero} · lavrado em {dataHora(a.lavrado_em)} · situação: {SITUACAO_AUTO[a.situacao]}</p>

        <dl className="dados" style={{ marginTop: 26 }}>
          <dt>Autuado</dt><dd><strong>{a.autuado_nome ?? '—'}</strong></dd>
          {a.autuado_documento && <><dt>CNPJ/CPF</dt><dd>{cnpj(a.autuado_documento)}</dd></>}
          {a.endereco && <><dt>Endereço</dt><dd>{a.endereco}, {m.nome} - {m.uf}</dd></>}
        </dl>

        <p className="texto">{TEXTO[a.tipo]?.(data(a.prazo), data(a.defesa_ate))}</p>
        <p className="texto" style={{ whiteSpace: 'pre-wrap' }}><strong>{a.tipo === 'apreensao' ? 'Produtos' : a.tipo === 'notificacao' ? 'Exigências' : 'Irregularidades'}:</strong> {a.descricao}</p>
        {a.base_legal && <p className="texto"><strong>Dispositivos legais:</strong> {a.base_legal}</p>}
        {a.penalidade && <p className="texto"><strong>Penalidade:</strong> {a.penalidade}{a.valor_multa ? `, multa de ${reais(Number(a.valor_multa))}` : ''}</p>}

        <div className="validade">
          {a.prazo && <div><span className="mudo pequeno">Prazo</span><b>{data(a.prazo)}</b></div>}
          {a.defesa_ate && <div><span className="mudo pequeno">Defesa até</span><b>{data(a.defesa_ate)}</b></div>}
          {a.encerrado_em && <div><span className="mudo pequeno">Encerrado</span><b>{data(a.encerrado_em)}</b></div>}
        </div>
        {a.encerrado_motivo && <p className="texto pequeno mudo">{a.encerrado_motivo}</p>}

        <div className="rodape">
          <div className="assinatura">
            {fiscal?.nome ?? ''}{fiscal?.matricula ? `, mat. ${fiscal.matricula}` : ''}<br />
            <span className="mudo">Autoridade sanitária</span>
          </div>
          <div className="assinatura">
            {a.recebido_por ?? ''}<br /><span className="mudo">Recebi a 2ª via</span>
          </div>
        </div>
        {a.testemunhas && <p className="texto pequeno">Testemunhas: {a.testemunhas}</p>}
        <p className="hash">Código {a.codigo_verificacao}</p>
      </article>
    </div>
  );
}
