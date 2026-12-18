import type { Situacao, Risco } from '@/lib/tipos';
import { SITUACAO, RISCO } from '@/lib/formato';

const PALAVRA: Record<Situacao, string> = {
  em_dia: 'EM DIA',
  vencendo: 'VENCENDO',
  vencido: 'VENCIDO',
  sem_alvara: 'SEM ALVARÁ',
  provisorio: 'PROVISÓRIO',
  encerrado: 'ENCERRADO',
  estadual: 'ESTADUAL',
  nao_sujeito: 'NÃO SUJEITO',
};

/** Carimbo circular da Vigilância Sanitária com a situação do estabelecimento. */
export function Selo({
  situacao, municipio, uf, detalhe, animar = false,
}: { situacao: Situacao; municipio: string; uf: string; detalhe?: string; animar?: boolean }) {
  const anel = `VIGILÂNCIA SANITÁRIA • ${municipio.toUpperCase()} - ${uf} • `;
  const palavra = PALAVRA[situacao];
  const tam = palavra.length > 9 ? 16 : 21;
  // o miolo do selo tem ~80px úteis na linha da palavra e ~70px na linha de baixo: comprime o que passar
  const largPalavra = palavra.length * tam * 0.66 > 80 ? 80 : undefined;
  const largDetalhe = detalhe && detalhe.length * 5.6 > 70 ? 70 : undefined;
  return (
    <svg
      className={`selo selo-${situacao}${animar ? ' selo-carimbar' : ''}`}
      viewBox="0 0 150 150"
      role="img"
      aria-label={`${SITUACAO[situacao].rotulo}${detalhe ? ', ' + detalhe : ''}`}
    >
      <defs>
        <path id="selo-circulo" d="M75,75 m-56,0 a56,56 0 1,1 112,0 a56,56 0 1,1 -112,0" />
      </defs>
      <circle cx="75" cy="75" r="71" fill="none" stroke="currentColor" strokeWidth="3" />
      <circle cx="75" cy="75" r="45" fill="none" stroke="currentColor" strokeWidth="1.5" />
      <text className="anel">
        <textPath href="#selo-circulo" textLength="345" lengthAdjust="spacingAndGlyphs">{anel}</textPath>
      </text>
      <text className="palavra" x="75" y={detalhe ? 78 : 82} textAnchor="middle" style={{ fontSize: tam }}
        textLength={largPalavra} lengthAdjust="spacingAndGlyphs">
        {palavra}
      </text>
      {detalhe && <text className="sub" x="75" y="96" textAnchor="middle"
        textLength={largDetalhe} lengthAdjust="spacingAndGlyphs">{detalhe}</text>}
    </svg>
  );
}

export function MarcaSituacao({ situacao }: { situacao: Situacao }) {
  return <span className={`marca-sit sit-${situacao}`}>{SITUACAO[situacao].rotulo}</span>;
}

const N: Record<Risco, number> = { nao_sujeito: 0, baixo: 1, medio: 2, alto: 3 };

export function MarcaRisco({ risco, rotulo = true }: { risco: Risco; rotulo?: boolean }) {
  return (
    <span className="risco-rotulo" title={RISCO[risco]}>
      <span className="risco" data-n={N[risco]} aria-hidden="true"><i /><i /><i /></span>
      {rotulo ? RISCO[risco] : <span className="sr-only">{RISCO[risco]}</span>}
    </span>
  );
}
