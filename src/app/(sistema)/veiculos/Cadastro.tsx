import { FormAcao } from '@/components/FormAcao';
import { operarVeiculo } from './acoes';
import { cargas } from '@/lib/veiculos';
type Cadastro = {
  id: string;
  placa: string;
  renavam: string;
  descricao: string;
  tipo_carga: string;
  refrigerado: boolean;
  proprietario_nome: string;
  proprietario_doc: string;
};
export function CadastroVeiculo({ municipio, v, cnpj }: { municipio: string; v?: Cadastro; cnpj?: string }) {
  return (
    <FormAcao
      acao={operarVeiculo}
      abrir={v ? 'Editar dados' : 'Cadastrar veículo'}
      ocultos={{ acao: 'cadastro', municipio, id: v?.id ?? '', ...(v ? { placa: v.placa } : {}) }}
      botao="Salvar veículo"
      campos={[
        ...(!v ? [{ nome: 'placa', rotulo: 'Placa', obrigatorio: true }] : []),
        {
          nome: 'renavam',
          rotulo: 'Renavam',
          padrao: v?.renavam ?? '',
          ajuda: '11 dígitos, incluindo os zeros iniciais.',
        },
        { nome: 'descricao', rotulo: 'Marca e modelo', padrao: v?.descricao ?? '' },
        {
          nome: 'tipo_carga',
          rotulo: 'Transporte',
          tipo: 'opcoes',
          opcoes: Object.entries(cargas),
          obrigatorio: true,
          padrao: v?.tipo_carga,
        },
        {
          nome: 'refrigerado',
          rotulo: 'Refrigeração',
          tipo: 'opcoes',
          opcoes: [
            ['sim', 'Sim'],
            ['nao', 'Não'],
          ],
          padrao: v?.refrigerado ? 'sim' : 'nao',
        },
        {
          nome: 'cnpj',
          rotulo: 'CNPJ da empresa vinculada',
          padrao: cnpj ?? '',
          ajuda: 'Informe um CNPJ cadastrado ou o nome do proprietário.',
        },
        { nome: 'proprietario_nome', rotulo: 'Proprietário', padrao: v?.proprietario_nome ?? '' },
        { nome: 'proprietario_doc', rotulo: 'Documento do proprietário', padrao: v?.proprietario_doc ?? '' },
      ]}
    />
  );
}
