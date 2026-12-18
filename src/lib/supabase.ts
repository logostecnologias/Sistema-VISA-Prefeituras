import { createServerClient } from '@supabase/ssr';
import { cookies } from 'next/headers';

export const SUPABASE_URL = process.env.NEXT_PUBLIC_SUPABASE_URL!;
export const SUPABASE_ANON = (process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY ?? process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY)!;

/** Cliente Supabase do lado do servidor, com a sessão do usuário (RLS aplicada). */
export async function supabaseServidor() {
  const jar = await cookies();
  return createServerClient(SUPABASE_URL, SUPABASE_ANON, {
    cookies: {
      getAll: () => jar.getAll(),
      setAll: (lista: { name: string; value: string; options?: object }[]) => {
        try {
          for (const { name, value, options } of lista) jar.set(name, value, options);
        } catch {
          // chamado de um Server Component: o proxy renova a sessão
        }
      },
    },
  });
}
