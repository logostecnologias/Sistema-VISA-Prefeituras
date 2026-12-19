'use client';

import Link from 'next/link';
import { usePathname } from 'next/navigation';

export function NavPortal({ slug, servicos }: { slug: string; servicos: boolean }) {
  const path = usePathname();
  const base = `/portal/${slug}`;
  const itens = [
    { href: base, rotulo: 'Início' },
    ...(servicos?[{href:base+'/servicos',rotulo:'Serviços'}]:[]),
    { href: `${base}/licenca`, rotulo: 'Pedir licença' },
    { href: `${base}/denuncia`, rotulo: 'Denunciar' },
    { href: `${base}/acompanhar`, rotulo: 'Acompanhar protocolo' },
    { href: '/verificar', rotulo: 'Verificar alvará' },
  ];
  return (
    <nav aria-label="Serviços">
      {itens.map((i) => (
        <Link key={i.href} href={i.href} aria-current={(i.href === base ? path === base : path.startsWith(i.href)) ? 'page' : undefined}>
          {i.rotulo}
        </Link>
      ))}
    </nav>
  );
}
