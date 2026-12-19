import { cache } from 'react';
import { cookies } from 'next/headers';
import { redirect } from 'next/navigation';
import { supabaseServidor } from './supabase';
import { marcaDoEndereco } from './marca';
import type { Municipio, Papel } from './tipos';

export const COOKIE_MUNICIPIO = 'visa_municipio';

export type Contexto = {
  usuario: { id: string; email: string };
  nome: string;
  papel: Papel;
  municipio: Municipio;
  municipios: Pick<Municipio, 'id' | 'nome' | 'uf'>[];
};

/**
 * Usuário logado + município ativo.
 * No endereço de uma prefeitura ({slug}.DOMINIO_BASE) o município é o do endereço, sem troca.
 * No domínio raiz (equipe da plataforma) vale o escolhido no cookie, ou o primeiro.
 */
export const contexto = cache(async (): Promise<Contexto> => {
  const sb = await supabaseServidor();
  const { data: u } = await sb.auth.getUser();
  if (!u.user) redirect('/entrar');

  const [{ data: municipios }, { data: membros }] = await Promise.all([
    sb.from('municipios').select('*').eq('ativo', true).order('nome'),
    sb.from('membros').select('municipio_id, papel, nome').eq('user_id', u.user.id).eq('ativo', true),
  ]);
  if (!municipios?.length) redirect('/entrar?erro=sem-municipio');

  const endereco = await marcaDoEndereco();
  let municipio: Municipio;
  let lista = municipios;
  if (endereco.slug) {
    const doEndereco = municipios.find((m) => m.slug === endereco.slug);
    if (!doEndereco) redirect('/sem-acesso');
    municipio = doEndereco as Municipio;
    lista = [doEndereco];
  } else {
    const escolhido = (await cookies()).get(COOKIE_MUNICIPIO)?.value;
    municipio = (municipios.find((m) => m.id === escolhido) ?? municipios[0]) as Municipio;
  }
  const membro = membros?.find((m) => m.municipio_id === municipio.id);

  if (!membro && (await sb.rpc('eh_operador')).data !== true) redirect('/sem-acesso');
  return {
    usuario: { id: u.user.id, email: u.user.email ?? '' },
    nome: membro?.nome ?? u.user.email ?? '',
    papel: (membro?.papel ?? 'admin') as Papel, // sem vínculo = operador da plataforma
    municipio,
    municipios: lista.map((m) => ({ id: m.id, nome: m.nome, uf: m.uf })),
  };
});

export const pode = {
  emitirAlvara: (p: Papel) => p === 'admin' || p === 'coordenacao',
  fiscalizar: (p: Papel) => p !== 'atendimento',
  configurar: (p: Papel) => p === 'admin' || p === 'coordenacao',
};
