'use client';

import { useState } from 'react';
export type Planilha = { nome: string; cabecalho: string[]; linhas: (string | number | null)[][] };

export function Exportar({ abas, arquivo }: { abas: Planilha[]; arquivo: string }) {
  const [ocupado, setOcupado] = useState(false);
  const [erro, setErro] = useState('');
  async function baixar() {
    setOcupado(true);
    setErro('');
    try {
      const { default: ExcelJS } = await import('exceljs');
      const livro = new ExcelJS.Workbook();
      for (const aba of abas) {
        const folha = livro.addWorksheet(aba.nome, { views: [{ state: 'frozen', ySplit: 1 }] });
        folha.columns = aba.cabecalho.map((header, i) => ({
          header,
          width: Math.min(
            65,
            Math.max(header.length + 5, 17, ...aba.linhas.slice(0, 150).map((r) => String(r[i] ?? '').length + 3)),
          ),
          style: header.includes('(R$)') ? { numFmt: '"R$" #,##0.00' } : {},
        }));
        folha.addRows(aba.linhas);
        folha.autoFilter = { from: { row: 1, column: 1 }, to: { row: 1, column: aba.cabecalho.length } };
        const h = folha.getRow(1);
        h.font = { bold: true, color: { argb: 'FFFFFFFF' } };
        h.height = 24;
        h.fill = { type: 'pattern', pattern: 'solid', fgColor: { argb: 'FF0F4C4A' } };
      }
      const url = URL.createObjectURL(
        new Blob([await livro.xlsx.writeBuffer()], {
          type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        }),
      );
      const a = document.createElement('a');
      a.href = url;
      a.download = arquivo + '.xlsx';
      a.click();
      setTimeout(() => URL.revokeObjectURL(url), 30000);
    } catch {
      setErro('Não foi possível criar a planilha. Tente novamente.');
    } finally {
      setOcupado(false);
    }
  }
  return (
    <div className="acoes-visa sem-imprimir">
      <button className="botao secundario" onClick={() => window.print()}>
        Imprimir / PDF
      </button>
      <button className="botao" onClick={baixar} disabled={ocupado}>
        {ocupado ? 'Preparando…' : 'Baixar Excel'}
      </button>
      {erro && <span role="alert">{erro}</span>}
    </div>
  );
}
