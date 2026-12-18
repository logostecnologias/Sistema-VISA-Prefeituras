'use client';

import Link from 'next/link';
import { usePathname } from 'next/navigation';

export type Contagens = { fila: number; pedidos: number; denuncias: number; prazos: number };

const ITENS: { href: string; rotulo: string; curto?: string; conta?: keyof Contagens }[] = [
  { href: '/', rotulo: 'Panorama', curto: 'Panorama' },
  { href: '/fila', rotulo: 'Fila de fiscalização', curto: 'Fila', conta: 'fila' },
  { href: '/pedidos', rotulo: 'Pedidos de licença', curto: 'Pedidos', conta: 'pedidos' },
  { href: '/denuncias', rotulo: 'Denúncias', curto: 'Denúncias', conta: 'denuncias' },
  { href: '/prazos', rotulo: 'Prazos', conta: 'prazos' },
  { href: '/estabelecimentos', rotulo: 'Estabelecimentos', curto: 'Buscar' },
  { href: '/cobranca', rotulo: 'Cobrança (SIA)' },
  { href: '/taxas', rotulo: 'Taxas e receita', curto: 'Taxas' },
  { href: '/veiculos', rotulo: 'Veículos', curto:'Veículos' },
  { href: '/gestao', rotulo: 'Gestão municipal', curto:'Gestão' },
];

function ativo(path: string, href: string) {
  return href === '/' ? path === '/' : path.startsWith(href);
}

export function Navegacao({ contagens }: { contagens: Contagens }) {
  const path = usePathname();
  return (
    <nav aria-label="Seções">
      {ITENS.map((i) => (
        <Link key={i.href} href={i.href} aria-current={ativo(path, i.href) ? 'page' : undefined}>
          {i.rotulo}
          {i.conta && contagens[i.conta] > 0 && <span className="contagem">{contagens[i.conta]}</span>}
        </Link>
      ))}
    </nav>
  );
}

export function Abas() {
  const path = usePathname();
  return (
    <nav className="abas" aria-label="Seções">
      {ITENS.map((i) => (
        <Link key={i.href} href={i.href} aria-current={ativo(path, i.href) ? 'page' : undefined}>
          {i.curto ?? i.rotulo}
        </Link>
      ))}
    </nav>
  );
}
