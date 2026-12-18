'use client';
import { useActionState, useState, startTransition } from 'react';
import { importar } from './acoes';
export function Importacao({ municipio, modelos }: { municipio: string; modelos: Record<string, string[]> }) {
  const [tipo, trocar] = useState('empresas');
  const [arquivo, setArquivo] = useState<File>();
  const [revisar, exibir] = useState(false);
  const [r, enviar, pendente] = useActionState(importar, {});
  const chave = revisar ? r.chave : undefined;
  return (
    <form
      className="form"
      action={enviar}
      onSubmit={(e) => {
        e.preventDefault();
        const f = new FormData(e.currentTarget);
        if (arquivo) f.set('arquivo', arquivo);
        exibir(true);
        startTransition(() => enviar(f));
      }}
    >
      <input type="hidden" name="municipio" value={municipio} />
      <input type="hidden" name="chave" value={chave ?? ''} />
      <label className="campo">
        Base
        <select
          name="tipo"
          value={tipo}
          disabled={pendente}
          onChange={(e) => {
            trocar(e.target.value);
            setArquivo(undefined);
            exibir(false);
          }}
        >
          <option value="empresas">Empresas e inscrições municipais</option>
          <option value="veiculos">Veículos</option>
          <option value="alvaras">Alvarás anteriores</option>
        </select>
      </label>
      <a
        href={'data:text/csv;charset=utf-8,' + encodeURIComponent('\uFEFF' + modelos[tipo].join(';') + '\r\n')}
        download={tipo + '.csv'}
      >
        Baixar modelo CSV
      </a>
      <p className="pequeno mudo">
        {tipo === 'empresas'
          ? 'CNPJ e razão social obrigatórios. Nos registros existentes, só preenche a inscrição municipal em branco. O CNAE deve constar no cadastro.'
          : tipo === 'veiculos'
            ? 'Use um CNPJ cadastrado, placa e tipo de carga (alimentos, agua, produtos_saude, misto ou pacientes). Refrigeração em sim ou não.'
            : 'Informe o CNPJ cadastrado, número e datas em DD/MM/AAAA. Histórico para conferência, sem gerar alvará ou QR Code.'}
      </p>
      <label className="campo">
        Arquivo CSV ou Excel • até 5 MB
        <input
          type="file"
          key={tipo}
          accept=".csv,.xlsx"
          disabled={pendente}
          onChange={(e) => {
            setArquivo(e.target.files?.[0]);
            exibir(false);
          }}
        />
      </label>
      {arquivo && <p>{arquivo.name}</p>}
      {revisar && r.erro && (
        <p className="aviso erro" role="alert">
          {r.erro}
        </p>
      )}
      {revisar && r.ok && <p className="aviso ok">{r.ok}</p>}
      {chave && (
        <div className="aviso info">
          <b>Prévia de {r.total} registros</b>
          {r.amostra?.map((a, i) => (
            <p key={i}>{a}</p>
          ))}
        </div>
      )}
      <button className="botao" disabled={!arquivo || pendente}>
        {pendente ? 'Processando…' : chave ? 'Confirmar importação' : 'Validar e visualizar'}
      </button>
    </form>
  );
}
