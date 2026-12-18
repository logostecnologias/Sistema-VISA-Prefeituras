'use client';

import { trocarMunicipio } from '@/app/acoes';

export function TrocaMunicipio({ atual, municipios }: { atual: string; municipios: { id: string; nome: string; uf: string }[] }) {
  return (
    <form action={trocarMunicipio}>
      <label className="sr-only" htmlFor="municipio">Município</label>
      <select id="municipio" name="municipio" defaultValue={atual} onChange={(e) => e.currentTarget.form?.requestSubmit()}>
        {municipios.map((m) => <option key={m.id} value={m.id}>{m.nome} / {m.uf}</option>)}
      </select>
    </form>
  );
}
