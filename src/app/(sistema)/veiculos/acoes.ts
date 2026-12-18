'use server';
import { redirect } from 'next/navigation';
import { revalidatePath } from 'next/cache';
import { contexto, pode } from '@/lib/contexto';
import { supabaseServidor } from '@/lib/supabase';
import type { Estado } from '@/app/acoes';
import { cnpjValido } from '@/lib/cnpj';
import { placa, placaValida, renavamValido, cargas, hojeLocal } from '@/lib/veiculos';

export async function operarVeiculo(_: Estado, form: FormData): Promise<Estado> {
  const ctx = await contexto(),
    sb = await supabaseServidor();
  const municipio_id = ctx.municipio.id;
  const ler = (k: string) => String(form.get(k) ?? '').trim();
  if (ler('municipio') !== municipio_id) return { erro: 'O município ativo mudou. Recarregue a página.' };
  const acao = ler('acao');
  const schema = await sb.from('veiculos').select('renavam').eq('municipio_id', municipio_id).limit(1);
  if (schema.error) return { erro: 'Módulo indisponível. Confira a atualização do banco de 17/12/2026.' };
  let id = ler('id');
  const { data: v } = id
    ? await sb.from('veiculos').select('*').eq('municipio_id', municipio_id).eq('id', id).maybeSingle()
    : { data: null };
  if (id && !v) return { erro: 'Veículo não encontrado neste município.' };
  let destino = '';
  if (acao === 'cadastro') {
    const p = placa(ler('placa')),
      renavam = ler('renavam'),
      tipo_carga = ler('tipo_carga');
    if (!placaValida(p) || !Object.hasOwn(cargas, tipo_carga))
      return { erro: 'Confira placa e tipo de transporte.' };
    if (renavam && !renavamValido(renavam)) return { erro: 'Confira os 11 dígitos do Renavam.' };
    const cnpj = ler('cnpj')
      .toUpperCase()
      .replace(/[.\/\s-]/g, '');
    if (cnpj && !cnpjValido(cnpj)) return { erro: 'CNPJ inválido.' };
    const { data: e } = cnpj
      ? await sb
          .from('estabelecimentos')
          .select('id')
          .eq('municipio_id', municipio_id)
          .eq('cnpj', cnpj)
          .maybeSingle()
      : { data: null };
    if (cnpj && !e) return { erro: 'CNPJ não encontrado no cadastro municipal.' };
    if (!e && !ler('proprietario_nome')) return { erro: 'Informe a empresa ou o proprietário.' };
    const dados = {
      municipio_id,
      estabelecimento_id: e?.id ?? null,
      placa: p,
      renavam: renavam || null,
      descricao: ler('descricao') || null,
      tipo_carga,
      refrigerado: ler('refrigerado') === 'sim',
      proprietario_nome: ler('proprietario_nome') || null,
      proprietario_doc: ler('proprietario_doc') || null,
    };
    const tab = sb.from('veiculos');
    const { data, error } = await (
      v ? tab.update(dados).eq('id', id).eq('municipio_id', municipio_id) : tab.insert(dados)
    )
      .select('id')
      .single();
    if (error)
      return { erro: error.code === '23505' ? 'Esta placa ou Renavam já está cadastrado.' : error.message };
    id = data.id;
  } else if (!v) return { erro: 'Selecione um veículo.' };
  else if (acao === 'inspecao' && pode.fiscalizar(ctx.papel)) {
    const resultado = ler('resultado'),
      exigencias = ler('exigencias'),
      prazo = ler('prazo');
    if (!['satisfatorio', 'com_exigencias', 'interditado', 'nao_localizado'].includes(resultado))
      return { erro: 'Escolha o resultado.' };
    if (resultado === 'com_exigencias' && (!exigencias || prazo < hojeLocal()))
      return { erro: 'Informe as exigências e o prazo.' };
    const { error } = await sb
      .from('inspecoes')
      .insert({
        municipio_id,
        veiculo_id: id,
        motivo: ler('motivo'),
        resultado,
        exigencias: resultado === 'com_exigencias' ? exigencias : null,
        prazo_exigencias: resultado === 'com_exigencias' ? prazo : null,
        observacoes: ler('observacoes') || null,
        fiscal_id: ctx.usuario.id,
        id_offline: ler('chave'),
      });
    if (error) return { erro: error.message };
  } else if (acao === 'alvara' && pode.emitirAlvara(ctx.papel)) {
    const valida_ate = ler('validade');
    if (valida_ate < hojeLocal()) return { erro: 'Confira a validade.' };
    const { data, error } = await sb
      .from('licencas')
      .insert({
        municipio_id,
        veiculo_id: id,
        valida_ate,
        atividades: [cargas[v.tipo_carga], v.refrigerado ? 'Refrigerado' : '', v.descricao, ler('atividades')]
          .filter(Boolean)
          .join(' · '),
      })
      .select('id')
      .single();
    if (error) return { erro: error.message };
    destino = '/alvara/' + data.id;
  } else if (acao === 'lancar' && pode.configurar(ctx.papel)) {
    const { error } = await sb.rpc('lancar_veiculo', {
      p_municipio: municipio_id,
      p_veiculo: id,
      p_taxa: ler('taxa'),
      p_vencimento: ler('vencimento'),
    });
    if (error) return { erro: error.message };
  } else return { erro: 'Ação não permitida.' };
  revalidatePath('/', 'layout');
  redirect(destino || '/veiculos/' + id + '?ok=' + acao);
}
