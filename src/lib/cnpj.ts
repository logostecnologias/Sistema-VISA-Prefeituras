/**
 * CNPJ numérico ou alfanumérico (IN RFB 2.229/2024): 12 posições [0-9A-Z] + 2 dígitos verificadores.
 * Valor de cada posição = código ASCII − 48. Mesma regra de public.cnpj_valido().
 */
export function cnpjValido(c: string) {
  if (!/^[0-9A-Z]{12}[0-9]{2}$/.test(c) || /^(.)\1{13}$/.test(c)) return false;
  const dv = (base: string, pesos: number[]) => {
    const s = [...base].reduce((t, ch, i) => t + (ch.charCodeAt(0) - 48) * pesos[i], 0);
    const r = s % 11;
    return r < 2 ? 0 : 11 - r;
  };
  const d1 = dv(c.slice(0, 12), [5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2]);
  const d2 = dv(c.slice(0, 12) + d1, [6, 5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2]);
  return c.slice(12) === `${d1}${d2}`;
}

/** Máscara enquanto digita: 00.000.000/0000-00 (aceita letras nas 12 primeiras posições). */
export function mascararCnpj(v: string) {
  const c = v.toUpperCase().replace(/[^0-9A-Z]/g, '').slice(0, 14);
  return [c.slice(0, 2), c.slice(2, 5), c.slice(5, 8)].filter(Boolean).join('.')
    + (c.length > 8 ? '/' + c.slice(8, 12) : '') + (c.length > 12 ? '-' + c.slice(12) : '');
}
