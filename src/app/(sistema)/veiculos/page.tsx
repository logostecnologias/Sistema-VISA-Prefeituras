import Link from 'next/link';
import { contexto } from '@/lib/contexto';
import { supabaseServidor } from '@/lib/supabase';
import { data, nomeDe } from '@/lib/formato';
import { cargas, hojeLocal, somarData } from '@/lib/veiculos';
import { CadastroVeiculo } from './Cadastro';
import { Exportar } from '@/components/Exportar';
type Veiculo = {
  id: string;
  placa: string;
  descricao: string;
  tipo_carga: string;
  proprietario_nome: string;
  estabelecimentos: { nome_fantasia: string; razao_social: string; cnpj: string } | null;
  licencas: { situacao: string; valida_ate: string }[];
};
export default async function Veiculos({
  searchParams,
}: {
  searchParams: Promise<{ q?: string; empresa?: string; pagina?: string; tipo?: string }>;
}) {
  const { municipio: m } = await contexto(),
    sb = await supabaseServidor();
  const { q = '', empresa, tipo = '' } = await searchParams;
  const hoje = hojeLocal(),
    aviso = somarData(hoje, 0, m.dias_aviso_vencimento);
  const { data: empresaAtual } = empresa
    ? await sb
        .from('estabelecimentos')
        .select('cnpj,nome_fantasia,razao_social')
        .eq('municipio_id', m.id)
        .eq('id', empresa)
        .maybeSingle()
    : { data: null };
  const lista: Veiculo[] = [];
  for (let i = 0; ; i += 500) {
    let req = sb
      .from('veiculos')
      .select(
        'id,placa,descricao,tipo_carga,proprietario_nome,estabelecimentos(nome_fantasia,razao_social,cnpj),licencas(situacao,valida_ate)',
      )
      .eq('municipio_id', m.id);
    if (empresa) req = req.eq('estabelecimento_id', empresa);
    const { data, error } = await req.order('placa').range(i, i + 499);
    if (error) return <p className="aviso erro">Não foi possível consultar a frota.</p>;
    lista.push(...(data as unknown as Veiculo[]));
    if (data.length < 500) break;
  }
  const frota = lista.map((v) => {
    const validade = v.licencas
      .filter((l) => l.situacao === 'vigente')
      .map((l) => l.valida_ate)
      .sort()
      .at(-1);
    const situacao = !validade
      ? 'Sem alvará'
      : validade < hoje
        ? 'Vencido'
        : validade < aviso
          ? 'Vencendo'
          : 'Em dia';
    return {
      ...v,
      validade,
      situacao,
      titular: v.estabelecimentos ? nomeDe(v.estabelecimentos) : v.proprietario_nome || 'Sem vínculo',
    };
  });
  const visiveis = frota.filter(
    (v) =>
      (!tipo || v.situacao === tipo) &&
      [v.placa, v.descricao, v.titular, cargas[v.tipo_carga], v.estabelecimentos?.cnpj]
        .join(' ')
        .toLowerCase()
        .replace(/[-.\/]/g, '')
        .includes(
          q
            .trim()
            .toLowerCase()
            .replace(/[-.\/]/g, ''),
        ),
  );
  const pagina = Math.max(
    1,
    Math.min(Math.ceil(visiveis.length / 50), parseInt((await searchParams).pagina || '1') || 1),
  );
  const link = (n: number) =>
    '/veiculos?' + new URLSearchParams({ q, tipo, empresa: empresa ?? '', pagina: String(n) });
  const status = ['Em dia', 'Vencendo', 'Vencido', 'Sem alvará'];
  return (
    <div className="visa-relatorio">
      <div className="cabeca">
        <div>
          <h1>Veículos</h1>
          <p className="apoio">
            {empresaAtual ? nomeDe(empresaAtual) : 'Licenciamento, inspeções e transporte sanitário'}
          </p>
        </div>
        <Exportar
          arquivo="frota"
          abas={[
            {
              nome: 'Veículos',
              cabecalho: ['Placa', 'Modelo', 'Titular', 'Transporte', 'Situação', 'Validade'],
              linhas: visiveis.map((v) => [
                v.placa,
                v.descricao,
                v.titular,
                cargas[v.tipo_carga],
                v.situacao,
                data(v.validade),
              ]),
            },
          ]}
        />
      </div>
      <div className="numeros">
        {status.map((s) => (
          <div key={s}>
            <span>{s}</span>
            <b>{frota.filter((v) => v.situacao === s).length}</b>
          </div>
        ))}
      </div>
      <div className="sem-imprimir">
        <CadastroVeiculo municipio={m.id} cnpj={empresaAtual?.cnpj} />
      </div>
      <section className="bloco visa-caixa">
        <form className="acoes-visa sem-imprimir">
          {empresa && <input type="hidden" name="empresa" value={empresa} />}
          <input
            className="busca"
            name="q"
            aria-label="Pesquisar frota"
            defaultValue={q}
            placeholder="Placa, empresa ou carga"
          />
          <select className="busca" name="tipo" aria-label="Situação" defaultValue={tipo}>
            <option value="">Todas as situações</option>
            {status.map((s) => (
              <option key={s}>{s}</option>
            ))}
          </select>
          <button className="botao">Buscar</button>
          <Link href="/veiculos">Ver frota completa</Link>
        </form>
        <p>
          {visiveis.length} veículos • página {pagina}
        </p>
        <div className="visa-scroll">
          <table className="visa-tabela">
            <thead>
              <tr>
                <th>Placa</th>
                <th>Responsável</th>
                <th>Transporte</th>
                <th>Licença</th>
              </tr>
            </thead>
            <tbody>
              {visiveis.slice((pagina - 1) * 50, pagina * 50).map((v) => (
                <tr key={v.id}>
                  <td>
                    <Link href={'/veiculos/' + v.id}>{v.placa}</Link>
                    <small>{v.descricao}</small>
                  </td>
                  <td>{v.titular}</td>
                  <td>{cargas[v.tipo_carga]}</td>
                  <td>
                    {v.situacao}
                    <small>{data(v.validade)}</small>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
        <div className="acoes-visa">
          {pagina > 1 && <Link href={link(pagina - 1)}>Anterior</Link>}
          {pagina * 50 < visiveis.length && <Link href={link(pagina + 1)}>Próxima</Link>}
        </div>
      </section>
    </div>
  );
}
