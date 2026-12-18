import Link from 'next/link';
import { notFound } from 'next/navigation';
import { contexto, pode } from '@/lib/contexto';
import { supabaseServidor } from '@/lib/supabase';
import { data, nomeDe, reais, RESULTADO_INSPECAO } from '@/lib/formato';
import { cargas, hojeLocal, somarData } from '@/lib/veiculos';
import { CadastroVeiculo } from '../Cadastro';
import { operarVeiculo } from '../acoes';
import { FormAcao } from '@/components/FormAcao';

export default async function Ficha({
  params,
  searchParams,
}: {
  params: Promise<{ id: string }>;
  searchParams: Promise<{ ok?: string }>;
}) {
  const { id } = await params,
    { ok } = await searchParams;
  const { municipio: m, papel } = await contexto(),
    sb = await supabaseServidor();
  const { data: v } = await sb
    .from('veiculos')
    .select('*,estabelecimentos(cnpj,nome_fantasia,razao_social)')
    .eq('municipio_id', m.id)
    .eq('id', id)
    .maybeSingle();
  if (!v) notFound();
  if (!('renavam' in v))
    return (
      <p className="aviso info">
        Aplique a atualização de banco de 17/12/2026 para habilitar o módulo de veículos.
      </p>
    );
  const hoje = hojeLocal(),
    ano = Number(hoje.slice(0, 4));
  const [ins, lic, lan, tax, uf] = await Promise.all([
    sb
      .from('inspecoes')
      .select('id,realizada_em,resultado,exigencias,prazo_exigencias,observacoes')
      .eq('municipio_id', m.id)
      .eq('veiculo_id', id)
      .order('realizada_em', { ascending: false }),
    sb
      .from('licencas')
      .select('id,ano,numero,valida_ate,situacao,emitida_em')
      .eq('municipio_id', m.id)
      .eq('veiculo_id', id)
      .order('valida_ate', { ascending: false }),
    sb
      .from('lancamentos')
      .select('id,exercicio,valor,situacao,identificador,vencimento')
      .eq('municipio_id', m.id)
      .eq('veiculo_id', id)
      .order('exercicio', { ascending: false }),
    sb
      .from('taxas')
      .select('*')
      .eq('municipio_id', m.id)
      .eq('aplica_a', 'veiculo')
      .eq('ativa', true)
      .eq('cobranca', 'anual')
      .eq('calculo', 'fixo'),
    sb.from('unidades_fiscais').select('valor,estimado').eq('municipio_id', m.id).eq('ano', ano).maybeSingle(),
  ]);
  if (ins.error || lic.error || lan.error || tax.error || uf.error)
    return <p className="aviso erro">Não foi possível consultar a situação completa do veículo.</p>;
  const ultima = ins.data[0],
    vigente = lic.data.find((l) => l.situacao === 'vigente');
  const apto =
    ultima?.resultado === 'satisfatorio' &&
    (!vigente || Date.parse(vigente.emitida_em) < Date.parse(ultima.realizada_em));
  const ocultos = { municipio: m.id, id };
  const opcoes: [string, string][] = tax.data
    .filter(
      (t) =>
        t.codigo_receita &&
        t.valor > 0 &&
        (!t.em_unidade_fiscal || (uf.data && !uf.data.estimado)) &&
        (m.slug !== 'cururupu' || t.codigo === (v.tipo_carga === 'pacientes' ? 'XXI-37' : 'XXI-36')),
    )
    .map((t) => [
      t.id,
      t.descricao + ' • ' + reais(Number(t.valor) * (t.em_unidade_fiscal ? Number(uf.data?.valor) : 1)),
    ]);
  return (
    <div className="visa-relatorio">
      <Link href="/veiculos">← Frota</Link>
      <div className="cabeca">
        <div>
          <h1>
            {v.placa} · {v.descricao}
          </h1>
          <p className="apoio">
            {cargas[v.tipo_carga]}
            {v.refrigerado ? ' • Refrigerado' : ''} • Renavam {v.renavam || 'não informado'}
          </p>
          {v.estabelecimentos && (
            <Link href={'/estabelecimentos/' + v.estabelecimento_id}>{nomeDe(v.estabelecimentos)}</Link>
          )}{' '}
          {v.proprietario_nome}
        </div>
      </div>
      {ok && <p className="aviso ok">Registro salvo.</p>}
      <CadastroVeiculo municipio={m.id} v={v} cnpj={v.estabelecimentos?.cnpj} />
      <div className="grade-2">
        <div className="visa-relatorio">
          <section className="bloco visa-caixa">
            <h2>Vistorias</h2>
            {pode.fiscalizar(papel) && (
              <FormAcao
                acao={operarVeiculo}
                ocultos={{ ...ocultos, acao: 'inspecao', chave: crypto.randomUUID() }}
                abrir="Registrar vistoria"
                botao="Salvar vistoria"
                campos={[
                  {
                    nome: 'motivo',
                    rotulo: 'Motivo',
                    tipo: 'opcoes',
                    opcoes: [
                      ['licenciamento', 'Licenciamento'],
                      ['rotina', 'Rotina'],
                      ['retorno', 'Retorno'],
                      ['denuncia', 'Denúncia'],
                    ],
                    padrao: 'licenciamento',
                  },
                  {
                    nome: 'resultado',
                    rotulo: 'Resultado',
                    tipo: 'opcoes',
                    obrigatorio: true,
                    opcoes: Object.entries(RESULTADO_INSPECAO).filter(([k]) => k !== 'fechado'),
                  },
                  {
                    nome: 'observacoes',
                    rotulo: 'Condições do transporte, higiene e conservação',
                    tipo: 'area',
                    obrigatorio: true,
                  },
                  { nome: 'exigencias', rotulo: 'Exigências', tipo: 'area' },
                  { nome: 'prazo', rotulo: 'Prazo para adequação', tipo: 'data' },
                ]}
              />
            )}
            {!ins.data.length && <p>Sem vistorias.</p>}
            {ins.data.map((i) => (
              <div key={i.id} className="visa-item">
                <div>
                  <strong>
                    {data(i.realizada_em)} · {RESULTADO_INSPECAO[i.resultado]}
                  </strong>
                  <p>{i.observacoes}</p>
                  {i.exigencias && (
                    <p>
                      {i.exigencias} • até {data(i.prazo_exigencias)}
                    </p>
                  )}
                </div>
              </div>
            ))}
          </section>
          <section className="bloco visa-caixa">
            <h2>Licenças</h2>
            {!apto && <p>Para emitir ou renovar, registre uma nova vistoria satisfatória.</p>}
            {apto && pode.emitirAlvara(papel) && (
              <FormAcao
                acao={operarVeiculo}
                ocultos={{ ...ocultos, acao: 'alvara' }}
                abrir={vigente ? 'Renovar licença' : 'Emitir licença'}
                botao="Confirmar emissão com QR Code"
                campos={[
                  {
                    nome: 'validade',
                    rotulo: 'Válida até',
                    tipo: 'data',
                    obrigatorio: true,
                    padrao: somarData(
                      vigente && vigente.valida_ate > hoje ? vigente.valida_ate : hoje,
                      m.validade_alvara_meses,
                    ),
                  },
                  { nome: 'atividades', rotulo: 'Condições adicionais', tipo: 'area' },
                ]}
              />
            )}
            {lic.data.map((l) => (
              <Link key={l.id} href={'/alvara/' + l.id}>
                Nº {l.numero}/{l.ano} ·{' '}
                {l.situacao === 'cancelada' ? 'Cancelada' : l.valida_ate < hoje ? 'Vencida' : 'Válida'} •{' '}
                {data(l.valida_ate)}
              </Link>
            ))}
          </section>
        </div>
        <section className="bloco visa-caixa">
          <h2>Cobrança por placa</h2>
          {m.slug === 'cururupu' && ['misto', 'alimentos', 'agua'].includes(v.tipo_carga) && (
            <p className="aviso info">
              Minuta em simulação • R$ 166,54 por veículo ao ano. Esse valor não gera lançamento.
            </p>
          )}
          {lan.data.map((l) => (
            <p key={l.id}>
              {l.exercicio} • {reais(Number(l.valor))} · {l.situacao} · {data(l.vencimento)}
            </p>
          ))}
          {pode.configurar(papel) &&
            !lan.data.some((l) => l.exercicio === ano && l.situacao !== 'cancelado') &&
            (!v.estabelecimento_id ? (
              <p>Vincule uma empresa para lançar no SIA.</p>
            ) : !opcoes.length ? (
              <p>Confira o código da receita e a unidade fiscal oficial de {ano} antes de lançar.</p>
            ) : (
              <FormAcao
                acao={operarVeiculo}
                ocultos={{ ...ocultos, acao: 'lancar' }}
                abrir={'Lançar taxa vigente de ' + ano}
                botao="Confirmar lançamento"
                campos={[
                  { nome: 'taxa', rotulo: 'Taxa ativa', tipo: 'opcoes', opcoes, obrigatorio: true },
                  {
                    nome: 'vencimento',
                    rotulo: 'Vencimento',
                    tipo: 'data',
                    obrigatorio: true,
                    padrao: somarData(hoje, 0, m.vencimento_dias ?? 30),
                  },
                ]}
              />
            ))}
          <Link href="/cobranca">Acompanhar lotes do SIA</Link>
        </section>
      </div>
    </div>
  );
}
