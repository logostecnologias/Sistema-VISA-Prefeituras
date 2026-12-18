'use client';

export function BotaoImprimir() {
  return <button className="botao" onClick={() => window.print()}>Imprimir ou salvar PDF</button>;
}
