'use server';

import { cookies } from 'next/headers';
import { redirect } from 'next/navigation';
import { revalidatePath } from 'next/cache';
import { supabaseServidor } from '@/lib/supabase';
import { contexto, COOKIE_MUNICIPIO, pode } from '@/lib/contexto';

export type Estado = { erro?: string; ok?: string } | undefined;

export async function entrar(_: Estado, form: FormData): Promise<Estado> {
  const sb = await supabaseServidor();
  const { error } = await sb.auth.signInWithPassword({
    email: String(form.get('email') ?? '').trim(),
    password: String(form.get('senha') ?? ''),
  });
  if (error) return { erro: 'E-mail ou senha não conferem. Confira e tente de novo.' };
  redirect('/');
}

export async function sair() {
  const sb = await supabaseServidor();
  await sb.auth.signOut();
  redirect('/entrar');
}

export async function trocarMunicipio(form: FormData) {
  (await cookies()).set(COOKIE_MUNICIPIO, String(form.get('municipio')), { path: '/', maxAge: 60 * 60 * 24 * 365 });
  redirect('/');
}

export async function emitirAlvara(_: Estado, form: FormData): Promise<Estado> {
  const ctx = await contexto();
  if (!pode.emitirAlvara(ctx.papel)) return { erro: 'Só a coordenação pode emitir alvará.' };
  const estabelecimento_id = String(form.get('estabelecimento_id'));
  const valida_ate = String(form.get('valida_ate'));
  if (!/^\d{4}-\d{2}-\d{2}$/.test(valida_ate)) return { erro: 'Informe a data de validade.' };

  const sb = await supabaseServidor();
  const pedido = String(form.get('solicitacao_id') ?? '');
  const {data: alvo} = await sb.from('estabelecimentos').select('id').eq('id',estabelecimento_id).eq('municipio_id',ctx.municipio.id).maybeSingle();
  if (!alvo) return {erro:'Estabelecimento fora do município.'};
  if (!pedido) {
    const {data: abertos, error} = await sb.from('solicitacoes').select('id').eq('municipio_id',ctx.municipio.id)
      .eq('estabelecimento_id',estabelecimento_id).in('situacao',['recebida','em_analise','pendente','vistoria']).limit(1);
    if (error || abertos?.length) return {erro:'Confira os pedidos na ficha e conclua a análise pelo pedido em aberto.'};
  }
  const atividades = String(form.get('atividades') ?? '').trim() || null;
  if (pedido) {
    const {data: licenca, error} = await sb.rpc('emitir_pedido', {
      p_municipio: ctx.municipio.id, p_pedido: pedido, p_estabelecimento: estabelecimento_id,
      p_validade: valida_ate, p_atividades: atividades,
    });
    if (error || !licenca) return {erro: error?.message ?? 'Não foi possível concluir o pedido.'};
    revalidatePath('/', 'layout');
    redirect('/alvara/' + licenca);
  }
  const { data, error } = await sb.from('licencas').insert({
    municipio_id: ctx.municipio.id, estabelecimento_id, valida_ate, atividades,
  }).select('id').single();
  if (error) return { erro: error.message };
  revalidatePath('/', 'layout');
  redirect(`/alvara/${data.id}`);
}

export async function cancelarAlvara(form: FormData) {
  const ctx = await contexto();
  if (!pode.emitirAlvara(ctx.papel)) throw new Error('Sem permissão');
  const id = String(form.get('id'));
  const motivo = String(form.get('motivo') ?? '').trim();
  if (!motivo) throw new Error('Informe o motivo do cancelamento');
  const sb = await supabaseServidor();
  const { error } = await sb.from('licencas').update({ situacao: 'cancelada', motivo_cancelamento: motivo }).eq('id', id).eq('municipio_id',ctx.municipio.id).select('id').single();
  if (error) throw new Error(error.message);
  revalidatePath('/', 'layout');
  redirect(`/alvara/${id}`);
}

export async function registrarInspecao(_: Estado, form: FormData): Promise<Estado> {
  const ctx = await contexto();
  if (!pode.fiscalizar(ctx.papel)) return { erro: 'Seu perfil não registra inspeções.' };
  const estabelecimento_id = String(form.get('estabelecimento_id'));
  const resultado = String(form.get('resultado') ?? '');
  if (!resultado) return { erro: 'Escolha o resultado da inspeção.' };
  const exigencias = String(form.get('exigencias') ?? '').trim() || null;
  const prazo = String(form.get('prazo_exigencias') ?? '') || null;
  if (resultado === 'com_exigencias' && !exigencias) return { erro: 'Descreva as exigências feitas ao estabelecimento.' };

  const sb = await supabaseServidor();
  const id_offline = String(form.get('id_offline') ?? '') || null;

  const {data:alvo}=await sb.from('estabelecimentos').select('id').eq('municipio_id',ctx.municipio.id).eq('id',estabelecimento_id).maybeSingle();
  if(!alvo)return {erro:'Confira o estabelecimento e o município ativo.'};
  if(id_offline){
    const {data:anterior}=await sb.from('inspecoes').select('id').eq('municipio_id',ctx.municipio.id).eq('id_offline',id_offline).maybeSingle();
    if(anterior)return {erro:'Essa inspeção já foi registrada. Para uma nova visita, abra uma nova ficha.'};
  }
  // fotos: enviadas ao bucket privado na pasta do município
  const fotos: string[] = [];
  for (const f of form.getAll('fotos')) {
    if (!(f instanceof File) || f.size === 0) continue;
    const ext = (f.name.split('.').pop() || 'jpg').toLowerCase().replace(/[^a-z0-9]/g, '');
    const caminho = `${ctx.municipio.id}/${estabelecimento_id}/${crypto.randomUUID()}.${ext}`;
    const { error } = await sb.storage.from('inspecoes').upload(caminho, f, { contentType: f.type || 'image/jpeg' });
    if (error) return { erro: `Falha ao enviar a foto ${f.name}: ${error.message}` };
    fotos.push(caminho);
  }

  // checklist do roteiro: campos "item:<id>" = C | NC | NA
  const checklist: Record<string, string> = {};
  for (const [k, v] of form.entries()) {
    if (k.startsWith('item:') && ['C', 'NC', 'NA'].includes(String(v))) checklist[k.slice(5)] = String(v);
  }
  const roteiro_id = String(form.get('roteiro_id') ?? '') || null;

  const { error } = await sb.from('inspecoes').insert({
    municipio_id: ctx.municipio.id,
    estabelecimento_id,
    roteiro_id,
    checklist: roteiro_id && Object.keys(checklist).length ? checklist : null,
    denuncia_id: String(form.get('denuncia_id') ?? '') || null,
    solicitacao_id: String(form.get('solicitacao_id') ?? '') || null,
    fiscal_id: ctx.usuario.id,
    motivo: String(form.get('motivo') ?? 'rotina'),
    resultado,
    exigencias,
    prazo_exigencias: prazo,
    observacoes: String(form.get('observacoes') ?? '').trim() || null,
    fotos,
    id_offline,
  });
  if (error && !error.message.includes('id_offline')) return { erro: `Não foi possível registrar: ${error.message}` };
  revalidatePath('/', 'layout');
  const volta = String(form.get('voltar') ?? '');
  redirect(volta.startsWith('/pedidos/') || volta.startsWith('/denuncias/') ? `${volta}?registrado=1` : `/estabelecimentos/${estabelecimento_id}?registrado=1`);
}

export async function salvarTaxa(_: Estado, form: FormData): Promise<Estado> {
  const ctx = await contexto();
  if (!pode.configurar(ctx.papel)) return { erro: 'Só a coordenação altera as taxas.' };
  const valor = Number(String(form.get('valor') ?? '').replace(/\./g, '').replace(',', '.'));
  if (!Number.isFinite(valor) || valor < 0) return { erro: 'Valor inválido.' };
  const sb = await supabaseServidor();
  const mudanca: Record<string, unknown> = { valor, descricao: String(form.get('descricao')).trim() };
  if (form.has('codigo_receita')) mudanca.codigo_receita = String(form.get('codigo_receita') ?? '').trim().slice(0, 30) || null;
  const { error } = await sb.from('taxas').update(mudanca)
    .eq('id', String(form.get('id'))).eq('municipio_id', ctx.municipio.id);
  if (error) return { erro: error.message };
  revalidatePath('/taxas');
  return { ok: 'Taxa atualizada.' };
}

export async function marcarRisco(form: FormData) {
  const ctx = await contexto();
  if (!pode.configurar(ctx.papel)) throw new Error('Sem permissão');
  const id = String(form.get('id'));
  const risco = String(form.get('risco'));
  const sb = await supabaseServidor();
  const auto = risco === 'automatico';
  const { error } = await sb.from('estabelecimentos')
    .update(auto ? { risco_manual: false } : { risco, risco_manual: true })
    .eq('id', id).eq('municipio_id', ctx.municipio.id);
  if (error) throw new Error(error.message);
  revalidatePath('/', 'layout');
}
