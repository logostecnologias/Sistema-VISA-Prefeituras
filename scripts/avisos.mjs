import { createClient } from '@supabase/supabase-js';
import nodemailer from 'nodemailer';
const env = process.env;
const enviar = process.argv.includes('--enviar');
const slug = env.VISA_MUNICIPIO;
if (!slug || !env.SUPABASE_SERVICE_ROLE_KEY)
  throw Error('Defina VISA_MUNICIPIO e as variáveis do servidor Supabase.');
const sb = createClient(env.SUPABASE_URL || env.NEXT_PUBLIC_SUPABASE_URL, env.SUPABASE_SERVICE_ROLE_KEY, {
  auth: { persistSession: false },
});
const resultado = async (consulta) => {
  const { data, error } = await consulta;
  if (error) throw Error(error.message);
  return data;
};
const m = await resultado(
  sb.from('municipios').select('id,nome,contato_publico').eq('slug', slug).eq('ativo', true).single(),
);
if (enviar && (!env.VISA_SMTP_URL || !env.VISA_REMETENTE || env.VISA_AUTORIZAR_EMAIL !== 'sim'))
  throw Error('Falta configurar e habilitar o envio de e-mails.');
const smtp = enviar ? nodemailer.createTransport(env.VISA_SMTP_URL) : null;
if (smtp) await smtp.verify();
let selecionados = 0,
  enviados = 0;
for (let de = 0; ; de += 500) {
  const lote = await resultado(
    sb
      .from('v_estabelecimentos')
      .select('licenca_id,email,valida_ate,alvara_numero,alvara_ano')
      .eq('municipio_id', m.id)
      .eq('situacao', 'vencendo')
      .eq('competencia', 'municipio')
      .not('email', 'is', null)
      .order('id')
      .range(de, de + 499),
  );
  for (const e of lote) {
    if (!/^[^\s,;<>@]+@[^\s,;<>@]+\.[^\s,;<>@]+$/.test(e.email)) continue;
    selecionados++;
    if (!smtp) continue;
    const { error } = await sb.from('avisos_vencimento').insert({ municipio_id: m.id, licenca_id: e.licenca_id });
    if (error?.code === '23505') continue;
    if (error) throw Error(error.message);
    const info = await smtp.sendMail({
      from: env.VISA_REMETENTE,
      to: e.email,
      subject: 'Vencimento do alvará sanitário • ' + m.nome,
      text:
        'O alvará sanitário nº ' +
        e.alvara_numero +
        '/' +
        e.alvara_ano +
        ' vence em ' +
        e.valida_ate.split('-').reverse().join('/') +
        '. Procure a Vigilância Sanitária de ' +
        m.nome +
        ' para verificar a renovação. ' +
        (m.contato_publico || ''),
    });
    if (!info.accepted?.length) throw Error('Envio recusado. Confira a reserva antes de tentar novamente.');
    await resultado(
      sb
        .from('avisos_vencimento')
        .update({ enviado_em: new Date().toISOString() })
        .eq('licenca_id', e.licenca_id)
        .eq('municipio_id', m.id),
    );
    enviados++;
  }
  if (lote.length < 500) break;
}
console.log({ municipio: slug, simulacao: !enviar, selecionados, enviados });
