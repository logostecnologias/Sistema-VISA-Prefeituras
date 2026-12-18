// Este módulo é usado apenas no servidor, inclusive pelo proxy.
export const SUPABASE_URL =
  process.env.NEXT_PUBLIC_SUPABASE_URL?.trim() || process.env.SUPABASE_URL?.trim() || '';
export const SUPABASE_ANON =
  process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY?.trim() ||
  process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY?.trim() ||
  process.env.SUPABASE_PUBLISHABLE_KEY?.trim() ||
  process.env.SUPABASE_ANON_KEY?.trim() || '';

export function faltasSupabase(portal: boolean) {
  const faltas: string[] = [];
  if (!URL.canParse(SUPABASE_URL) || !/^https?:\/\//i.test(SUPABASE_URL)) faltas.push('NEXT_PUBLIC_SUPABASE_URL');
  if (!SUPABASE_ANON) faltas.push('NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY');
  if (portal && !process.env.SUPABASE_SERVICE_ROLE_KEY?.trim()) faltas.push('SUPABASE_SERVICE_ROLE_KEY');
  return faltas;
}
