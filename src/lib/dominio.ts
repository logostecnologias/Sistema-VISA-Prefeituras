/*
 * Cada prefeitura tem o próprio endereço: {slug}.{DOMINIO_BASE}
 *   ex.: cururupu.visa.com.br   (em teste: cururupu.localhost:3100)
 * O domínio raiz (sem subdomínio) é da equipe da plataforma (operadores).
 * Se DOMINIO_BASE não estiver configurado, ou o host for outro (ex.: preview de deploy),
 * nenhuma regra de endereço é aplicada.
 */

export type Endereco = {
  /** O host bate com DOMINIO_BASE (raiz ou subdomínio). */
  configurado: boolean;
  /** Slug da prefeitura quando o acesso vem por um subdomínio. */
  slug: string | null;
};

const semPorta = (h: string) => h.toLowerCase().trim().replace(/:\d+$/, '');
// Na Vercel, cada município tem um alias de produção no mesmo nível do projeto.
const separador = (base: string) => base.endsWith('.vercel.app') ? '-' : '.';

export function dominioBase() {
  const base = process.env.DOMINIO_BASE;
  return base ? semPorta(base.replace(/^https?:\/\//, '')) : null;
}

export function lerEndereco(host: string | null | undefined): Endereco {
  const base = dominioBase();
  if (!base || !host) return { configurado: false, slug: null };
  const h = semPorta(host);
  if (h === base || h === `www.${base}`) return { configurado: true, slug: null };
  if (h.endsWith(separador(base) + base)) {
    const sub = h.slice(0, -(base.length + 1));
    if (sub && !sub.includes('.')) return { configurado: true, slug: sub };
  }
  return { configurado: false, slug: null };
}

/** Endereço completo de uma prefeitura, mantendo protocolo e porta do acesso atual. */
export function enderecoDaPrefeitura(slug: string, hostAtual?: string | null) {
  const base = dominioBase();
  if (!base) return null;
  const porta = hostAtual?.match(/:(\d+)$/)?.[0] ?? '';
  const protocolo = base === 'localhost' || base.endsWith('.localhost') ? 'http' : 'https';
  return `${protocolo}://${slug}${separador(base)}${base}${porta}`;
}
