'use server';

import { supabaseServico, prefeituraDoPortal, slugDoEndereco } from '@/lib/servico';
import { cnpjValido } from '@/lib/cnpj';
import { normalizarCnpj } from '@/lib/formato';
import { arquivosDoForm, enviarArquivos } from '@/lib/arquivos';
import type {
  Analise, Atividade, ConsultaCnpj, DocumentoRequerido, ResultadoAcompanhar, ResultadoDenuncia, ResultadoPedido,
  Acompanhamento,
} from '@/lib/portal';

// Ações do portal público (sem login). Tudo é validado de novo no banco.

const texto = (f: FormData, k: string, max = 300) => String(f.get(k) ?? '').trim().slice(0, max);
const robo = (f: FormData) => String(f.get('site') ?? '') !== ''; // campo escondido: só robôs preenchem
const mensagem = (e: { message: string } | null) =>
  (e?.message ?? 'Não foi possível concluir agora. Tente de novo em alguns minutos.').replace(/^.*?ERROR:\s*/, '');

async function municipio(slug: string) {
  const pref = await prefeituraDoPortal(slug);
  if (!pref) throw new Error('Portal indisponível.');
  return pref;
}

/** Consultas usadas também pelo balcão: valem mesmo com o portal desligado. */
async function municipioAtivo(slug: string) {
  const endereco = await slugDoEndereco();
  if (endereco && endereco !== slug) throw new Error("Município inválido.");
  if (!/^[a-z0-9-]+$/.test(slug)) throw new Error('Município inválido.');
  const { data } = await supabaseServico().from('municipios').select('id').eq('slug', slug).eq('ativo', true).maybeSingle();
  if (!data) throw new Error('Município não encontrado.');
  return data as { id: string };
}

export async function consultarCnpj(slug: string, valor: string): Promise<ConsultaCnpj> {
  const pref = await municipioAtivo(slug);
  const cnpj = normalizarCnpj(valor);
  if (!cnpjValido(cnpj)) return { erro: 'CNPJ inválido. Confira os números digitados.' };
  const sb = supabaseServico();
  const { data: e } = await sb.from('v_estabelecimentos')
    .select('id, razao_social, nome_fantasia, logradouro, numero, complemento, bairro, cep, situacao, valida_ate, cnae_principal, cnaes_secundarios, area_m2, empregados, licenca_id')
    .eq('municipio_id', pref.id).eq('cnpj', cnpj).maybeSingle();
  let pedido: string | null = null;
  let temLicenca = false;
  if (e) {
    const [{ data: p }, { count }] = await Promise.all([
      sb.from('solicitacoes').select('protocolo').eq('estabelecimento_id', e.id)
        .in('situacao', ['recebida', 'em_analise', 'pendente', 'vistoria']).limit(1).maybeSingle(),
      sb.from('licencas').select('id', { count: 'exact', head: true }).eq('estabelecimento_id', e.id),
    ]);
    pedido = p?.protocolo ?? null;
    temLicenca = (count ?? 0) > 0;
  }
  return {
    cnpj,
    pedido_aberto: pedido,
    cadastro: e ? {
      razao_social: e.razao_social, nome_fantasia: e.nome_fantasia, logradouro: e.logradouro, numero: e.numero,
      complemento: e.complemento, bairro: e.bairro, cep: e.cep, situacao: e.situacao, valida_ate: e.valida_ate,
      cnaes: [e.cnae_principal, ...(e.cnaes_secundarios ?? [])].filter(Boolean) as string[],
      area_m2: e.area_m2, empregados: e.empregados, tem_licenca: temLicenca,
    } : null,
  };
}

export async function analisarAtividades(slug: string, codigos: string[], tipo: string): Promise<Analise> {
  const pref = await municipioAtivo(slug);
  const lista = [...new Set(codigos.map((c) => c.replace(/\D/g, '')).filter((c) => c.length === 7))].slice(0, 30);
  if (!lista.length) return { erro: 'Informe ao menos a atividade principal (CNAE com 7 dígitos).' };
  const sb = supabaseServico();
  const { data, error } = await sb.rpc('analisar_atividades', { p_municipio: pref.id, p_cnaes: lista });
  if (error) return { erro: mensagem(error) };
  const linhas = (data ?? []) as (Omit<Atividade, 'perguntas'> & { perguntas: number[] | null })[];
  const faltando = lista.filter((c) => !linhas.some((l) => l.codigo === c));
  if (faltando.length) return { erro: `CNAE não encontrado na tabela oficial: ${faltando.join(', ')}. Confira no cartão do CNPJ.` };
  const numeros = [...new Set(linhas.flatMap((l) => l.perguntas ?? []))];
  const { data: perg } = numeros.length
    ? await sb.from('cnae_perguntas').select('numero, pergunta').in('numero', numeros)
    : { data: [] as { numero: number; pergunta: string }[] };
  const atividades: Atividade[] = linhas.map((l) => ({
    ...l,
    perguntas: (l.perguntas ?? []).map((n) => perg?.find((p) => p.numero === n)).filter(Boolean) as Atividade['perguntas'],
  }));
  const t = ['inicial', 'renovacao', 'alteracao'].includes(tipo) ? tipo : 'inicial';
  const [medio, alto] = await Promise.all(
    (['medio', 'alto'] as const).map((r) =>
      sb.rpc('documentos_requeridos', { p_municipio: pref.id, p_cnaes: lista, p_risco: r, p_tipo: t })),
  );
  return {
    atividades,
    documentos: { medio: (medio.data ?? []) as DocumentoRequerido[], alto: (alto.data ?? []) as DocumentoRequerido[] },
  };
}

/** Monta o pedido a partir do formulário (usado no portal e no balcão). */
export async function dadosDoPedido(form: FormData) {
  const respostas: Record<string, boolean> = {};
  for (const [k, v] of form.entries()) if (k.startsWith('resposta:')) respostas[k.slice(9)] = v === 'sim';
  return {
    cnpj: normalizarCnpj(texto(form, 'cnpj')),
    tipo: texto(form, 'tipo'),
    razao_social: texto(form, 'razao_social', 200),
    nome_fantasia: texto(form, 'nome_fantasia', 200),
    cnae_principal: texto(form, 'cnae_principal').replace(/\D/g, ''),
    cnaes_secundarios: texto(form, 'cnaes_secundarios', 1000).split(/[^0-9]+/).filter((c) => c.length === 7),
    logradouro: texto(form, 'logradouro', 200), numero: texto(form, 'numero', 20), complemento: texto(form, 'complemento', 100),
    bairro: texto(form, 'bairro', 100), cep: texto(form, 'cep', 10), telefone: texto(form, 'telefone', 40),
    email: texto(form, 'email', 120),
    area_m2: texto(form, 'area_m2', 12).replace(/\./g, '').replace(',', '.'),
    empregados: texto(form, 'empregados', 6),
    solicitante_nome: texto(form, 'solicitante_nome', 150), solicitante_cpf: texto(form, 'solicitante_cpf', 20),
    solicitante_email: texto(form, 'solicitante_email', 120), solicitante_telefone: texto(form, 'solicitante_telefone', 40),
    rt_nome: texto(form, 'rt_nome', 150), rt_conselho: texto(form, 'rt_conselho', 40), rt_registro: texto(form, 'rt_registro', 40),
    respostas,
    autodeclaracao: form.get('autodeclaracao') === 'sim',
    origem: texto(form, 'origem', 20),
    protocolo_externo: texto(form, 'protocolo_externo', 60),
  };
}

export async function enviarPedido(slug: string, form: FormData): Promise<ResultadoPedido> {
  if (robo(form)) return { erro: 'Não foi possível enviar.' };
  const pref = await municipio(slug);
  const arquivos = arquivosDoForm(form);
  if (typeof arquivos === 'string') return { erro: arquivos };
  const sb = supabaseServico();
  const { data, error } = await sb.rpc('portal_solicitar', { p_municipio: pref.id, p: await dadosDoPedido(form) });
  if (error) return { erro: mensagem(error) };
  const s = data?.[0];
  if (!s) return { erro: 'Não foi possível registrar o pedido.' };

  let aviso: string | undefined;
  if (arquivos.length) {
    const { enviados, falhas } = await enviarArquivos(sb, `${pref.id}/solicitacoes/${s.id}`, arquivos);
    const { error: e2 } = await sb.rpc('portal_complementar', {
      p_municipio: pref.id, p_protocolo: s.protocolo, p_token: s.token, p_texto: null, p_anexos: enviados,
    });
    if (falhas.length || e2) {
      aviso = `O pedido foi registrado, mas ${falhas.length || 'alguns'} arquivo(s) não chegaram. Envie de novo pela página "Acompanhar protocolo".`;
    }
  }
  return {
    protocolo: s.protocolo, token: s.token, risco: s.risco, provisoria_ate: s.provisoria_ate,
    codigo_verificacao: s.codigo_verificacao, aviso,
  };
}

export async function enviarDenuncia(slug: string, form: FormData): Promise<ResultadoDenuncia> {
  if (robo(form)) return { erro: 'Não foi possível enviar.' };
  const pref = await municipio(slug);
  const arquivos = arquivosDoForm(form, 'foto');
  if (typeof arquivos === 'string') return { erro: arquivos };
  const sb = supabaseServico();
  const anonima = form.get('identificar') !== 'sim';
  const { data, error } = await sb.rpc('portal_denunciar', {
    p_municipio: pref.id,
    p: {
      categoria: texto(form, 'categoria', 30), descricao: texto(form, 'descricao', 4000),
      estabelecimento: texto(form, 'estabelecimento', 200), local: texto(form, 'local', 300),
      bairro: texto(form, 'bairro', 100), cnpj: normalizarCnpj(texto(form, 'cnpj', 30)),
      anonima, nome: texto(form, 'nome', 150), contato: texto(form, 'contato', 150),
    },
  });
  if (error) return { erro: mensagem(error) };
  const d = data?.[0];
  if (!d) return { erro: 'Não foi possível registrar a denúncia.' };
  let aviso: string | undefined;
  if (arquivos.length) {
    const { enviados, falhas } = await enviarArquivos(sb, `${pref.id}/denuncias/${d.id}`, arquivos.map((a) => ({ ...a, tipo: 'foto' })));
    const { error: e2 } = await sb.rpc('portal_complementar', {
      p_municipio: pref.id, p_protocolo: d.protocolo, p_token: d.token, p_texto: null, p_anexos: enviados,
    });
    if (falhas.length || e2) aviso = 'A denúncia foi registrada, mas alguma foto não chegou. Envie de novo pelo acompanhamento.';
  }
  return { protocolo: d.protocolo, token: d.token, aviso };
}

async function buscar(prefId: string, protocolo: string, token: string) {
  const { data, error } = await supabaseServico().rpc('portal_acompanhar', {
    p_municipio: prefId, p_protocolo: protocolo, p_token: token,
  });
  if (error) return { erro: mensagem(error) };
  if (!data) return { erro: 'Protocolo ou código de acompanhamento não confere. Confira os dois e tente de novo.' };
  return { dados: data as Acompanhamento };
}

export async function acompanhar(slug: string, _: ResultadoAcompanhar, form: FormData): Promise<ResultadoAcompanhar> {
  const pref = await municipio(slug);
  const protocolo = texto(form, 'protocolo', 30).toUpperCase();
  const token = texto(form, 'codigo', 20).toUpperCase();
  if (!protocolo || !token) return { erro: 'Informe o protocolo e o código de acompanhamento.' };
  const r = await buscar(pref.id, protocolo, token);
  return { ...r, token };
}

export async function complementar(slug: string, anterior: ResultadoAcompanhar, form: FormData): Promise<ResultadoAcompanhar> {
  const pref = await municipio(slug);
  const protocolo = texto(form, 'protocolo', 30).toUpperCase();
  const token = texto(form, 'codigo', 20).toUpperCase();
  const msg = texto(form, 'mensagem', 2000);
  const arquivos = arquivosDoForm(form);
  if (typeof arquivos === 'string') return { ...anterior, erro: arquivos, ok: undefined };
  if (!msg && !arquivos.length) return { ...anterior, erro: 'Escreva uma mensagem ou anexe um arquivo.', ok: undefined };
  const atual = await buscar(pref.id, protocolo, token);
  if (!atual.dados) return { ...anterior, erro: atual.erro, ok: undefined };
  const sb = supabaseServico();
  const pasta = `${pref.id}/${atual.dados.tipo === 'pedido' ? 'solicitacoes' : 'denuncias'}/${(atual.dados as unknown as { id: string }).id}`;
  const { enviados, falhas } = await enviarArquivos(sb, pasta, arquivos);
  const { error } = await sb.rpc('portal_complementar', {
    p_municipio: pref.id, p_protocolo: protocolo, p_token: token, p_texto: msg || null, p_anexos: enviados,
  });
  if (error) return { ...anterior, erro: mensagem(error), ok: undefined };
  const novo = await buscar(pref.id, protocolo, token);
  return {
    dados: novo.dados, token,
    ok: falhas.length ? `Enviado, mas ${falhas.length} arquivo(s) não chegaram: ${falhas.join(', ')}.` : 'Recebido. A Vigilância Sanitária foi avisada.',
  };
}
