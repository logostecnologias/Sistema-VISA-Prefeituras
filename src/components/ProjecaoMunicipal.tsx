import { reais, numero } from '@/lib/formato';

type Receita = { situacao: string; estabelecimentos: number; valor: number };

export function irregular(r: Receita) {
  return ['vencido', 'sem_alvara', 'provisorio'].includes(r.situacao);
}

export function ProjecaoMunicipal({ nome, receita }: { nome: string; receita: Receita[] | null }) {
  const pendentes = receita?.filter(irregular) ?? [];
  const quantidade = pendentes.reduce((s, r) => s + Number(r.estabelecimentos), 0);
  const total = (linhas: Receita[]) => reais(linhas.reduce((s, r) => s + Number(r.valor), 0));

  return (
    <section className="bloco visa-caixa" style={{ marginBottom: 24, minWidth: 0 }}>
      <h2>Projeção de arrecadação sanitária</h2>
      <p className="apoio">{nome} · Estimativa com as taxas municipais cadastradas.</p>
      <div className="visa-total" style={{ marginBlock: 16 }}>
        {receita?.length ? <>
          <div><span>Regularização de {numero(quantidade)} estabelecimentos</span><h2>{total(pendentes)}</h2></div>
          <div><span>Receita anual com todos em dia</span><h2>{total(receita)}</h2></div>
        </> : <span>{receita ? 'Sem dados para estimar a arrecadação.' : 'Não foi possível carregar a estimativa.'}</span>}
      </div>
      <p className="pequeno">A receita anual já inclui a regularização. A estimativa exclui veículos, taxas por evento e estabelecimentos de competência estadual.</p>
    </section>
  );
}
