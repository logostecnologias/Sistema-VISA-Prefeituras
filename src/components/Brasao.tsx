/** Brasão do município. Sem imagem cadastrada, mostra um escudo neutro com a inicial. */
export function Brasao({ url, nome, tamanho = 44 }: { url: string | null; nome: string; tamanho?: number }) {
  if (url) {
    // eslint-disable-next-line @next/next/no-img-element
    return <img className="brasao" src={url} alt={`Brasão de ${nome}`} width={tamanho} height={tamanho} />;
  }
  return (
    <svg className="brasao brasao-vazio" width={tamanho} height={tamanho} viewBox="0 0 44 44" aria-hidden="true">
      <path d="M22 3 L39 8 V21 C39 31 31.5 37.5 22 41 C12.5 37.5 5 31 5 21 V8 Z"
        fill="none" stroke="currentColor" strokeWidth="2" strokeLinejoin="round" />
      <path d="M22 7.5 L35 11.3 V21 C35 28.6 29.4 33.8 22 36.7 C14.6 33.8 9 28.6 9 21 V11.3 Z"
        fill="none" stroke="currentColor" strokeWidth="0.8" opacity="0.6" />
      <text x="22" y="27.5" textAnchor="middle" fontSize="15" fontWeight="800" fill="currentColor">
        {nome.trim().charAt(0).toUpperCase()}
      </text>
    </svg>
  );
}
