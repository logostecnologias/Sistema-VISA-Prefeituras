-- Classificação padrão de risco sanitário por CNAE (prefixo: divisão, classe ou subclasse).
-- PRELIMINAR: montada a partir das atividades de interesse da vigilância sanitária
-- (IN Anvisa nº 66/2020, Res. CIB/MA nº 88/2020). Cada município revisa e ajusta em
-- cnae_risco_municipio, que prevalece. O prefixo mais longo vence.

insert into public.cnae_risco (prefixo, risco, observacao) values
  -- Indústria de alimentos e bebidas
  ('10',      'alto',  'Fabricação de produtos alimentícios'),
  ('11',      'alto',  'Fabricação de bebidas'),
  ('1091102', 'medio', 'Padaria e confeitaria com predominância de produção própria'),
  ('1096100', 'medio', 'Fabricação de alimentos e pratos prontos'),
  -- Indústria de medicamentos, cosméticos, saneantes e produtos para saúde
  ('2110',    'alto',  'Fabricação de farmoquímicos'),
  ('2121',    'alto',  'Fabricação de medicamentos para uso humano'),
  ('2123',    'alto',  'Fabricação de preparações farmacêuticas'),
  ('2061',    'medio', 'Fabricação de sabões e detergentes'),
  ('2062',    'medio', 'Fabricação de produtos de limpeza'),
  ('2063',    'alto',  'Fabricação de cosméticos e perfumaria'),
  ('3250',    'alto',  'Fabricação de instrumentos e materiais médicos e odontológicos'),
  ('3600',    'alto',  'Captação, tratamento e distribuição de água'),
  -- Comércio atacadista
  ('4631',    'medio', 'Atacado de leite e laticínios'),
  ('4632',    'medio', 'Atacado de cereais e leguminosas'),
  ('4633',    'medio', 'Atacado de hortifrutigranjeiros'),
  ('4634',    'medio', 'Atacado de carnes, pescados e derivados'),
  ('4635',    'medio', 'Atacado de bebidas'),
  ('4637',    'medio', 'Atacado especializado em produtos alimentícios'),
  ('4639',    'medio', 'Atacado de produtos alimentícios em geral'),
  ('4644',    'alto',  'Atacado de medicamentos'),
  ('4645',    'medio', 'Atacado de instrumentos e materiais médico-hospitalares'),
  ('4646',    'medio', 'Atacado de cosméticos e produtos de higiene'),
  ('4649408', 'medio', 'Atacado de produtos de higiene, limpeza e conservação domiciliar'),
  ('4691',    'medio', 'Atacado de mercadorias em geral com predominância de alimentos'),
  -- Comércio varejista
  ('4711',    'medio', 'Supermercados e hipermercados'),
  ('4712',    'medio', 'Minimercados, mercearias e armazéns'),
  ('4721',    'medio', 'Padaria, confeitaria, laticínios e frios (revenda)'),
  ('4722',    'medio', 'Açougues e peixarias'),
  ('4723',    'medio', 'Comércio de bebidas'),
  ('4724',    'medio', 'Hortifrutigranjeiros'),
  ('4729',    'medio', 'Outros produtos alimentícios'),
  ('4771701', 'medio', 'Drogarias'),
  ('4771702', 'alto',  'Farmácia de manipulação'),
  ('4771703', 'medio', 'Produtos farmacêuticos homeopáticos'),
  ('4771704', 'medio', 'Medicamentos veterinários'),
  ('4772',    'baixo', 'Cosméticos, perfumaria e higiene pessoal'),
  ('4773',    'medio', 'Artigos médicos e ortopédicos'),
  ('4789005', 'baixo', 'Produtos saneantes domissanitários'),
  -- Alimentação
  ('5611',    'medio', 'Restaurantes, bares e lanchonetes'),
  ('5612',    'medio', 'Serviços ambulantes de alimentação'),
  ('5620',    'medio', 'Alimentação para eventos, coletiva e cantinas'),
  ('5510',    'baixo', 'Hotéis e similares'),
  -- Saúde
  ('8610',    'alto',  'Atendimento hospitalar'),
  ('8621',    'alto',  'Remoção de pacientes / UTI móvel'),
  ('8622',    'medio', 'Remoção de pacientes (exceto UTI móvel)'),
  ('8630',    'medio', 'Atenção ambulatorial (clínicas e consultórios)'),
  ('8630501', 'alto',  'Clínica com procedimentos cirúrgicos'),
  ('8630502', 'alto',  'Clínica com exames complementares'),
  ('8640',    'alto',  'Serviços de complementação diagnóstica e terapêutica'),
  ('8650',    'medio', 'Profissionais da saúde (exceto médicos e odontólogos)'),
  ('8690',    'medio', 'Outras atividades de atenção à saúde'),
  ('8711',    'alto',  'Instituições de longa permanência para idosos'),
  ('8712',    'medio', 'Assistência domiciliar'),
  ('8720',    'medio', 'Atenção psicossocial e a dependentes químicos'),
  ('7500',    'medio', 'Atividades veterinárias'),
  -- Serviços de interesse da saúde
  ('8122',    'medio', 'Imunização e controle de pragas urbanas'),
  ('8511',    'medio', 'Creches'),
  ('8512',    'medio', 'Pré-escola'),
  ('9313',    'baixo', 'Academias'),
  ('9601',    'baixo', 'Lavanderias'),
  ('9602',    'baixo', 'Cabeleireiros e tratamento de beleza'),
  ('9602502', 'medio', 'Estética e outros cuidados com a beleza'),
  ('9603',    'medio', 'Atividades funerárias'),
  ('9609206', 'medio', 'Tatuagem e piercing')
on conflict (prefixo) do update set risco = excluded.risco, observacao = excluded.observacao;
