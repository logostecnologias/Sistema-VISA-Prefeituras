import { createServerClient } from '@supabase/ssr';
import { NextResponse, type NextRequest } from 'next/server';
import { SUPABASE_URL, SUPABASE_ANON, faltasSupabase } from './lib/configuracao-supabase';

// Renova a sessão do Supabase em toda requisição e manda quem não entrou para /entrar.
export async function proxy(req: NextRequest) {
  if (req.nextUrl.pathname === '/demonstracao' && process.env.VISA_DEMO_LOCAL === '1') return NextResponse.next();
  const p = req.nextUrl.pathname;
  if (p === '/apresentacao.html') return NextResponse.next();
  const faltas = faltasSupabase(p === '/portal' || p.startsWith('/portal/'));
  if (faltas.length) {
    console.error('Configuração ausente ou inválida no servidor', faltas);
    return new NextResponse(
      '<!doctype html><html lang="pt-BR"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Vigilância Sanitária</title><main style="max-width:36rem;margin:12vh auto;padding:24px;font:18px system-ui;color:#0f4c4a"><b>Vigilância Sanitária Municipal</b><h1>Serviço temporariamente indisponível</h1><p>A conexão com o banco de dados precisa ser configurada pela equipe responsável.</p><a href="">Tentar novamente</a></main></html>',
      { status: 503, headers: { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store', 'Retry-After': '60' } },
    );
  }
  let res = NextResponse.next({ request: req });
  const supabase = createServerClient(SUPABASE_URL, SUPABASE_ANON, {
    cookies: {
      getAll: () => req.cookies.getAll(),
      setAll: (lista: { name: string; value: string; options?: object }[]) => {
        for (const { name, value } of lista) req.cookies.set(name, value);
        res = NextResponse.next({ request: req });
        for (const { name, value, options } of lista) res.cookies.set(name, value, options);
      },
    },
  });
  const { data } = await supabase.auth.getUser();
  const publico = p.startsWith('/entrar') || p.startsWith('/verificar') || p === '/portal' || p.startsWith('/portal/');
  if (!data.user && !publico) {
    const url = req.nextUrl.clone();
    url.pathname = '/entrar';
    url.search = '';
    return NextResponse.redirect(url);
  }
  return res;
}

export const config = {
  matcher: ['/((?!_next/static|_next/image|favicon.ico|.*\\.(?:svg|png|jpg|webp|ico)$).*)'],
};
