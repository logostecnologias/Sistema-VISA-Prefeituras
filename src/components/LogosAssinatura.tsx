/** Assinatura da família de sistemas da Logos Tecnologias (ver _identidade-logos/IDENTIDADE.md). */
export function LogosSimbolo({ tamanho = 18, escuro = false }: { tamanho?: number; escuro?: boolean }) {
  return (
    <svg width={tamanho} height={tamanho} viewBox="0 0 1000 1000" aria-hidden="true" className="logos-simbolo">
      <path d="M860 140 L140 860 H860" fill="none" stroke="#F77C20" strokeWidth="280" strokeLinecap="round" strokeLinejoin="round" />
      <circle cx="140" cy="140" r="140" fill={escuro ? '#FFFFFF' : '#0E0E10'} />
    </svg>
  );
}

export function LogosAssinatura({ escuro = false }: { escuro?: boolean }) {
  return (
    <a className={`logos-assinatura${escuro ? ' escuro' : ''}`} href="https://logostecnologias.com" target="_blank" rel="noreferrer">
      <LogosSimbolo escuro={escuro} />
      <span>Logos Tecnologias</span>
    </a>
  );
}
