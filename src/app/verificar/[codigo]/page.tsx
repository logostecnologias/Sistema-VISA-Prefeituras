import Link from 'next/link';
import { supabaseServidor } from '@/lib/supabase';
import { cnpj, data } from '@/lib/formato';
import { Selo } from '@/components/Selo';

export const metadata = { title: 'Verificação de alvará sanitário', robots: { index: false } };

type Resultado = {
  valido: boolean; situacao: 'vigente' | 'vencido' | 'cancelado'; numero: number; ano: number;
  emitida_em: string; valida_ate: string; estabelecimento: string; cnpj: string | null; placa: string | null;
  municipio: string; uf: string; orgao: string; hash: string;
};

const FRASE = {
  vigente: 'Este alvará é autêntico e está válido.',
  vencido: 'Este alvará é autêntico, mas está vencido.',
  cancelado: 'Este alvará foi cancelado pela Vigilância Sanitária.',
};

export default async function Verificacao({ params }: { params: Promise<{ codigo: string }> }) {
  const { codigo } = await params;
  const sb = await supabaseServidor();
  const cod = decodeURIComponent(codigo).toUpperCase();
  if (cod.startsWith('PV-')) return <Provisoria codigo={cod} />;
  const { data: linhas } = await sb.rpc('verificar_alvara', { p_codigo: cod });
  const r = (linhas as Resultado[] | null)?.[0];

  return (
    <main className="documento-tela">
      <article className="folha" style={{ maxWidth: 620 }}>
        {r ? (
          <>
            <div style={{ display: 'flex', gap: 24, alignItems: 'center', flexWrap: 'wrap' }}>
              <Selo
                situacao={r.situacao === 'vigente' ? 'em_dia' : r.situacao === 'vencido' ? 'vencido' : 'encerrado'}
                municipio={r.municipio} uf={r.uf} detalhe={`até ${data(r.valida_ate)}`} animar
              />
              <div style={{ flex: 1, minWidth: 220 }}>
                <h1 style={{ margin: 0, fontSize: 'var(--fs-4)' }}>{FRASE[r.situacao]}</h1>
                <p className="mudo" style={{ marginTop: 6 }}>{r.orgao} de {r.municipio} - {r.uf}</p>
              </div>
            </div>
            <dl className="dados" style={{ marginTop: 28 }}>
              <dt>Estabelecimento</dt><dd><strong>{r.estabelecimento}</strong></dd>
              {r.cnpj && <><dt>CNPJ</dt><dd>{cnpj(r.cnpj)}</dd></>}
              {r.placa && <><dt>Placa</dt><dd>{r.placa}</dd></>}
              <dt>Alvará</dt><dd>Nº {String(r.numero).padStart(4, '0')}/{r.ano}</dd>
              <dt>Emitido em</dt><dd>{data(r.emitida_em)}</dd>
              <dt>Válido até</dt><dd>{data(r.valida_ate)}</dd>
            </dl>
            <p className="hash" style={{ marginTop: 28 }}>Registro {r.hash}</p>
          </>
        ) : (
          <>
            <h1 style={{ marginTop: 0, fontSize: 'var(--fs-4)' }}>Nenhum alvará encontrado com este código</h1>
            <p className="mudo" style={{ marginTop: 10 }}>
              Confira se o código foi digitado igual ao do documento ({decodeURIComponent(codigo)}). Se estiver
              correto, o documento não foi emitido por este sistema: procure a Vigilância Sanitária do município.
            </p>
          </>
        )}
        <p style={{ marginTop: 28 }}><Link href="/verificar">Verificar outro código</Link></p>
      </article>
    </main>
  );
}

type ResultadoProvisoria = {
  valido: boolean; situacao: 'vigente' | 'vencida' | 'cancelada' | 'substituida'; protocolo: string; provisoria_ate: string;
  concedida_em: string; estabelecimento: string; cnpj: string; municipio: string; uf: string; orgao: string;
};

const FRASE_PROV = {
  vigente: 'Esta licença provisória é autêntica e está válida.',
  vencida: 'Esta licença provisória é autêntica, mas venceu.',
  cancelada: 'Esta licença provisória foi cancelada pela Vigilância Sanitária.',
  substituida: 'Esta licença provisória foi substituída pelo alvará sanitário definitivo.',
};

async function Provisoria({ codigo }: { codigo: string }) {
  const sb = await supabaseServidor();
  const { data: linhas } = await sb.rpc('verificar_provisoria', { p_codigo: codigo });
  const r = (linhas as ResultadoProvisoria[] | null)?.[0];
  return (
    <main className="documento-tela">
      <article className="folha" style={{ maxWidth: 620 }}>
        {r ? (
          <>
            <div style={{ display: 'flex', gap: 24, alignItems: 'center', flexWrap: 'wrap' }}>
              <Selo situacao={r.valido ? 'provisorio' : 'encerrado'} municipio={r.municipio} uf={r.uf}
                detalhe={`até ${data(r.provisoria_ate)}`} animar />
              <div style={{ flex: 1, minWidth: 220 }}>
                <h1 style={{ margin: 0, fontSize: 'var(--fs-4)' }}>{FRASE_PROV[r.situacao]}</h1>
                <p className="mudo" style={{ marginTop: 6 }}>{r.orgao} de {r.municipio} - {r.uf}</p>
              </div>
            </div>
            <dl className="dados" style={{ marginTop: 28 }}>
              <dt>Estabelecimento</dt><dd><strong>{r.estabelecimento}</strong></dd>
              <dt>CNPJ</dt><dd>{cnpj(r.cnpj)}</dd>
              <dt>Protocolo</dt><dd>{r.protocolo}</dd>
              <dt>Concedida em</dt><dd>{data(r.concedida_em)}</dd>
              <dt>Válida até</dt><dd>{data(r.provisoria_ate)}</dd>
            </dl>
            <p className="pequeno mudo" style={{ marginTop: 20 }}>
              Licença provisória por autodeclaração (médio risco), válida até a vistoria e a decisão final do pedido.
            </p>
          </>
        ) : (
          <>
            <h1 style={{ marginTop: 0, fontSize: 'var(--fs-4)' }}>Nenhuma licença encontrada com este código</h1>
            <p className="mudo" style={{ marginTop: 10 }}>Confira se o código foi digitado igual ao do documento ({codigo}).</p>
          </>
        )}
        <p style={{ marginTop: 28 }}><Link href="/verificar">Verificar outro código</Link></p>
      </article>
    </main>
  );
}
