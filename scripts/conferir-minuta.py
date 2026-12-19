"""Uso na raiz da plataforma: python scripts/conferir-minuta.py [caminho do PDF]. Requer PyMuPDF."""
import hashlib
import json
import re
import sys
from pathlib import Path
import fitz

pdf = Path(sys.argv[1]) if len(sys.argv)>1 else next(Path('..').glob('Med*Cururupu*.pdf'))
doc = fitz.open(pdf)
assert len(doc)==10
cat = json.loads(Path('src/lib/minuta-cururupu.json').read_text(encoding='utf8'))
def partes(c):
    return tuple(map(int,c.split('.')))
def moeda(v):
    return f'{v/100:.2f}'.replace('.',',')
itens=[]
for pagina in list(doc)[2:]:
    for tabela in pagina.find_tables().tables:
        for linha in tabela.extract()[1:]:
            grupo,nome,quando,ref,preco=[' '.join(s.split()) for s in linha]
            valores=[int(v.replace(',','')) for v in re.findall(r'\d+,\d\d',preco)] or [0]
            faixa=' a ' in ref or ' e ' in ref
            if faixa:
                a,b=map(partes,re.split(' a | e ',ref))
                codigos=[x for x in cat if x['grupo']==int(grupo[0]) and a<=partes(x['codigo'])<=b+(999,)]
            else:
                lista=ref.split(' / ')
                if '217.11' in lista: lista=lista[:-1]+['217.11.1','217.11.2']
                codigos=[x for x in cat if x['codigo'] in lista]
                assert len(lista)==len(codigos),ref
            assert codigos,ref
            result='Valor confere'
            if faixa or ' ou ' in preco:
                result='Conferir enquadramento'
            divergencias=[]
            if ref=='192 a 194.41':
                result='Conferir faixa e exceções por cômodo'
                codigos=[x for x in codigos if x['codigo'] not in ('194.19','194.22','194.26')]
            for x in codigos:
                n=x['centavos']
                if n is None or (n==0 and 'ISENTO' in nome):continue
                if not min(valores)<=n<=max(valores):
                    divergencias.append(x['codigo']+' (catálogo R$ '+moeda(n)+')')
            if divergencias: result='Divergência em '+', '.join(divergencias)
            if ref.startswith('164 /'):result='Dois valores, vinculação a confirmar'
            itens.append(f'| {pagina.number+1} | {grupo[0]} | {ref} | {preco} | {result} | {quando} |')
assert len(itens)==44
cab="""# Cururupu • conferência do anexo de taxas

Comparação da minuta municipal de dez páginas com o catálogo de simulação da LOGOS. A numeração e a data estão em branco. Não ativar como lei publicada.

- Páginas 1 a 3. Abertura é ato inicial. Renovação anual tem tabela própria. Para fiscalização de múltiplas atividades, conferir a regra de somatório e a portaria de enquadramento por CNAE e porte citada na página 10.
- Página 9. O código 211.01 é segunda via. O 217.07 é cadastro. Ambos custam R$ 65,53 na minuta. Nenhum estabelece uma taxa geral adicional para a primeira via.
- Páginas 7, 8 e 10. Os itens 189.1, 189.2, 193.01 e 210.04 seguem bloqueados no simulador por divergência. Não usar o catálogo como fonte de valores oficiais.
- A comparação de faixas verifica apenas os valores presentes no grupo, sem presumir cobertura de todas as atividades. Regras de soma como 178.14 não têm tarifa própria. As exceções por cômodo (194.19, 194.22 e 194.26) não foram comparadas à faixa anual. Na faixa por área, 197.02 é isento.

| Pág. | Grupo | Referência | Minuta | Conferência | Critério do anexo |
|---|---|---|---|---|---|
"""
Path('docs/Conferencia-taxas.md').write_text(cab+'\n'.join(itens)+'\n\nSHA-256 do PDF '+hashlib.sha256(pdf.read_bytes()).hexdigest()+'\n',encoding='utf8')
