export const cargas: Record<string, string> = {
  alimentos: 'Alimentos e perecíveis',
  agua: 'Água potável • caminhão-pipa',
  produtos_saude: 'Produtos de saúde',
  misto: 'Carga mista',
  pacientes: 'Transporte de pacientes',
};
export function placa(v: string) {
  return v.toUpperCase().replace(/[ -]/g, '');
}
export function placaValida(v: string) {
  return /^[A-Z]{3}\d[A-Z0-9]\d{2}$/.test(v);
}
export function renavamValido(v: string) {
  if (!/^\d{11}$/.test(v) || /^(.)\1+$/.test(v)) return false;
  const resto = [3, 2, 9, 8, 7, 6, 5, 4, 3, 2].reduce((s, p, i) => s + p * Number(v[i]), 0) % 11;
  return Number(v[10]) === (resto < 2 ? 0 : 11 - resto);
}
export function hojeLocal() {
  return new Intl.DateTimeFormat('sv-SE', { timeZone: 'America/Fortaleza' }).format(new Date());
}
export function somarData(base: string, meses = 0, dias = 0) {
  const d = new Date(base + 'T12:00:00Z');
  const dia = d.getUTCDate();
  d.setUTCDate(1);
  d.setUTCMonth(d.getUTCMonth() + meses);
  const fim = new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + 1, 0)).getUTCDate();
  d.setUTCDate(Math.min(fim, dia) + dias);
  return d.toISOString().slice(0, 10);
}
