import { Brasao } from '@/components/Brasao';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { contexto, pode } from '@/lib/contexto';
import { supabaseServidor } from '@/lib/supabase';
import { cnpj, data, nomeDe, endereco } from '@/lib/formato';
import { qrSvg, urlBase } from '@/lib/qr';
import { Selo } from '@/components/Selo';
import { BotaoImprimir } from './BotaoImprimir';
import { cancelarAlvara } from '@/app/acoes';

export const metadata = { title: 'Alvará sanitário' };

export default async function Alvara({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const ctx = await contexto();
  const sb = await supabaseServidor();
  const { data: l } = await sb
    .from('licencas')
    .select('*, estabelecimentos(*), municipios(*), veiculos(placa)')
    .eq('municipio_id',ctx.municipio.id)
    .eq('id', id)
    .maybeSingle();
  if (!l) notFound();
  const e = l.estabelecimentos;
  const m = l.municipios;
  const hoje = new Date().toISOString().slice(0, 10);
  const situacao = l.situacao === 'cancelada' ? 'encerrado' : l.valida_ate < hoje ? 'vencido' : 'em_dia';
  const link = `${await urlBase()}/verificar/${l.codigo_verificacao}`;
  const qr = await qrSvg(link);

  return (
    <div className="documento-tela">
      <div className="barra-acoes">
        <Link href={e ? `/estabelecimentos/${e.id}` : '/veiculos/'+l.veiculo_id} className="botao secundario">Voltar</Link>
        <span style={{ display: 'flex', gap: 10 }}>
          {l.situacao === 'vigente' && pode.emitirAlvara(ctx.papel) && (
            <details>
              <summary className="botao perigo">Cancelar alvará</summary>
              <form action={cancelarAlvara} className="form bloco"
                style={{ position: 'absolute', zIndex: 5, padding: 16, width: 320, marginTop: 8 }}>
                <input type="hidden" name="id" value={l.id} />
                <div className="campo">
                  <label htmlFor="motivo">Motivo do cancelamento</label>
                  <textarea id="motivo" name="motivo" rows={3} required />
                </div>
                <button className="botao">Confirmar cancelamento</button>
              </form>
            </details>
          )}
          <BotaoImprimir />
        </span>
      </div>

      <article className={`folha${l.situacao === 'cancelada' ? ' cancelada' : ''}`}>
        <div className="topo">
          <Brasao url={m.brasao_url} nome={m.nome} tamanho={56} />
          <div style={{ flex: 1 }}>
            <div className="ente">Prefeitura Municipal de {m.nome} - {m.uf}</div>
            <div className="orgao">{m.secretaria_nome ? `${m.secretaria_nome}, ` : ''}{m.orgao_nome}</div>
          </div>
        </div>

        <h1>Alvará Sanitário</h1>
        <p className="num">Nº {String(l.numero).padStart(4, '0')}/{l.ano}</p>

        <Selo situacao={situacao} municipio={m.nome} uf={m.uf} detalhe={`até ${data(l.valida_ate)}`} />

        <p className="titular">{e ? nomeDe(e) : 'Veículo • '+l.veiculos?.placa}</p>
        {e && (
          <p className="mudo">
            {e.razao_social && e.nome_fantasia ? `${e.razao_social}, ` : ''}CNPJ {cnpj(e.cnpj)}
            <br />{endereco(e)}{e.complemento ? `, ${e.complemento}` : ''}, {m.nome} - {m.uf}
          </p>
        )}

        <p className="texto">
          A {m.orgao_nome} de {m.nome} concede o presente Alvará Sanitário ao {e?'estabelecimento':'veículo'} acima, que atende às
          exigências sanitárias para o exercício das atividades abaixo, nos termos da legislação sanitária vigente.
        </p>
        {l.atividades && <p className="texto"><strong>Atividades licenciadas:</strong> {l.atividades}</p>}

        <div className="validade">
          <div><span className="mudo pequeno">Emitido em</span><b>{data(l.emitida_em)}</b></div>
          <div><span className="mudo pequeno">Válido até</span><b>{data(l.valida_ate)}</b></div>
          {l.situacao === 'cancelada' && <div><span className="mudo pequeno">Cancelado</span><b>{l.motivo_cancelamento}</b></div>}
        </div>

        <div className="rodape">
          <div className="qr">
            <span dangerouslySetInnerHTML={{ __html: qr }} />
            <span>
              Confira a validade em<br />{link.replace(/^https?:\/\//, '').replace(/\/verificar\/.*/, '/verificar')}
              <br />com o código <b>{l.codigo_verificacao}</b>
            </span>
          </div>
          <div className="assinatura">
            {m.responsavel_nome ?? ''}<br />
            <span className="mudo">{m.responsavel_cargo ?? m.orgao_nome}</span>
          </div>
        </div>
        <p className="hash">Registro {l.hash}</p>
      </article>
    </div>
  );
}
