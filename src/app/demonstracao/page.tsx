import { notFound } from 'next/navigation';
import { Simulador } from '@/components/Simulador';
import exemplos from '@/lib/exemplos.json';
import { perfis } from '@/lib/simulacao';

export const dynamic = 'force-dynamic';
export default function Demonstracao() {
  if (process.env.VISA_DEMO_LOCAL !== '1') notFound();
  const empresas = exemplos.cnaes.map((codigo, i) => ({
    id: 'exemplo-' + codigo,
    nome:perfis[codigo][0],
    cnaes: [codigo],
    porte: 'Mínimo na LC • hipótese',
    risco: codigo.startsWith('47717') ? 'alto' : 'medio',
    competencia: 'municipio',
    situacao: ['em_dia', 'sem_alvara', 'vencido'][i % 3],
  }));
  return (
    <main className="principal visa-demo">
      <p className="visa-etiqueta">Vigilância Sanitária • Cururupu / MA • Demonstração local</p>
      <Simulador empresas={empresas} atual={exemplos.centavos} frota={1240} demo />
    </main>
  );
}
