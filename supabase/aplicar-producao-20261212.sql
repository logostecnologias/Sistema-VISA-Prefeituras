-- =====================================================================
-- APLICAR EM PRODUÇÃO (12/12/2026): cole tudo no SQL Editor do Supabase e clique em Run.
--   1. migration 20261212000006 (CNAEs da Resolução CIB/MA 88/2020, competência, UFIM, porte, taxas)
--   2. taxas, UFIM e faixas de porte de Cururupu (LC nº 367/2014)
-- Roda numa transação: se der qualquer erro, nada é aplicado.
-- No fim aparece um resumo para conferir.
-- =====================================================================
begin;

-- =============================================================================
-- Classificação oficial por CNAE (Resolução CIB/MA nº 88/2020) e cálculo das taxas
--
-- 1. cnae_risco passa a ser a lista oficial da Resolução CIB/MA nº 88/2020
--    (Anexos I, II e III), com a COMPETÊNCIA de cada atividade (Estado ou Município).
--    Ela substitui a classificação preliminar. Os ajustes por município
--    (cnae_risco_municipio) continuam valendo e passam a poder mudar também a competência.
--    • Anexo I   → risco alto
--    • Anexo II  → risco médio
--    • Anexo III → risco "depende de informação": entra como médio (resposta negativa).
--      Se a resposta às perguntas do Anexo IV for positiva, o risco é alto: a VISA marca
--      o risco do estabelecimento manualmente.
--    • CNAE fora da lista: baixo risco ou não sujeito, dispensado de licença
--      (Lei 13.874/2019 e Resolução CGSIM nº 57/2020) → "nao_sujeito".
-- 2. Estabelecimento com alguma atividade de competência estadual: licenciado pela
--    SUVISA/SES-MA. Nova situação "estadual" (o município não emite o alvará).
-- 3. Unidade fiscal por ano (UFIM e equivalentes), porte do estabelecimento e
--    regras de taxa por CNAE e por porte. A função taxas_devidas() calcula o que
--    cada estabelecimento paga.
-- =============================================================================

-- ---------------------------------------------------------------------
-- 1. CNAE: risco, competência e perguntas do Anexo IV
-- ---------------------------------------------------------------------
alter table public.cnae_risco
  add column if not exists competencia text not null default 'municipio'
    check (competencia in ('municipio', 'estado')),
  add column if not exists anexo text check (anexo in ('I', 'II', 'III')),
  add column if not exists perguntas int[],                  -- Anexo III: perguntas do Anexo IV
  add column if not exists fonte text;

alter table public.cnae_risco_municipio
  add column if not exists competencia text check (competencia in ('municipio', 'estado'));  -- null = segue o padrão

create table if not exists public.cnae_perguntas (
  numero   int primary key,
  pergunta text not null
);

-- a classificação preliminar sai; entra a lista oficial
delete from public.cnae_risco;

insert into public.cnae_risco (prefixo, risco, competencia, anexo, perguntas, observacao) values
  ('0892403', 'alto', 'estado', 'I', null, 'Refino e outros tratamentos do sal'),
  ('1032501', 'alto', 'estado', 'I', null, 'Fabricação de conservas de palmito'),
  ('1041400', 'alto', 'estado', 'I', null, 'Fabricação de óleos vegetais em bruto, exceto óleo de milho'),
  ('1042200', 'alto', 'estado', 'I', null, 'Fabricação de óleos vegetais refinados, exceto óleo de milho'),
  ('1053800', 'alto', 'estado', 'I', null, 'Fabricação de sorvetes e outros gelados comestíveis'),
  ('1061902', 'alto', 'estado', 'I', null, 'Fabricação de produtos do arroz'),
  ('1062700', 'alto', 'estado', 'I', null, 'Moagem de trigo e fabricação de derivados'),
  ('1065102', 'alto', 'estado', 'I', null, 'Fabricação de óleo de milho em bruto'),
  ('1065103', 'alto', 'estado', 'I', null, 'Fabricação de óleo de milho refinado'),
  ('1072401', 'alto', 'estado', 'I', null, 'Fabricação de açúcar de cana refinado'),
  ('1072402', 'alto', 'estado', 'I', null, 'Fabricação de açúcar de cereais (dextrose) e de beterraba'),
  ('1081302', 'alto', 'estado', 'I', null, 'Torrefação e moagem de café'),
  ('1082100', 'alto', 'estado', 'I', null, 'Fabricação de produtos à base de café'),
  ('1091101', 'alto', 'estado', 'I', null, 'Fabricação de produtos de panificação industrial'),
  ('1099602', 'alto', 'estado', 'I', null, 'Fabricação de pós alimentícios'),
  ('1099603', 'alto', 'estado', 'I', null, 'Fabricação de fermentos e leveduras'),
  ('1099606', 'alto', 'estado', 'I', null, 'Fabricação de adoçantes naturais e artificiais'),
  ('1099607', 'alto', 'estado', 'I', null, 'Fabricação de alimentos dietéticos e complementos alimentares'),
  ('1099699', 'alto', 'estado', 'I', null, 'Fabricação de outros produtos alimentícios não especificados anteriormente'),
  ('1121600', 'alto', 'estado', 'I', null, 'Fabricação de águas envasadas'),
  ('1122404', 'alto', 'estado', 'I', null, 'Fabricação de bebidas isotônicas'),
  ('1122499', 'alto', 'estado', 'I', null, 'Fabricação de outras bebidas não alcoólicas não especificadas anteriormente'),
  ('1742701', 'alto', 'estado', 'I', null, 'Fabricação de fraldas descartáveis'),
  ('1742702', 'alto', 'estado', 'I', null, 'Fabricação de absorventes higiênicos'),
  ('2052500', 'alto', 'estado', 'I', null, 'Fabricação de desinfestantes domissanitários'),
  ('2061400', 'alto', 'estado', 'I', null, 'Fabricação de sabões e detergentes sintéticos'),
  ('2062200', 'alto', 'estado', 'I', null, 'Fabricação de produtos de limpeza e polimento'),
  ('2063100', 'alto', 'estado', 'I', null, 'Fabricação de cosméticos, produtos de perfumaria e de higiene pessoal'),
  ('2110600', 'alto', 'estado', 'I', null, 'Fabricação de produtos farmoquímicos'),
  ('2121101', 'alto', 'estado', 'I', null, 'Fabricação de medicamentos alopáticos para uso humano'),
  ('2121102', 'alto', 'estado', 'I', null, 'Fabricação de medicamentos homeopáticos para uso humano'),
  ('2121103', 'alto', 'estado', 'I', null, 'Fabricação de medicamentos fitoterápicos para uso humano'),
  ('2123800', 'alto', 'estado', 'I', null, 'Fabricação de preparações farmacêuticas'),
  ('2660400', 'alto', 'estado', 'I', null, 'Fabricação de aparelhos eletromédicos e eletroterapêuticos e equipamentos de irradiação'),
  ('3250701', 'alto', 'estado', 'I', null, 'Fabricação de instrumentos não eletrônicos e utensílios para uso médico, cirúrgico, odontológico e de laboratório'),
  ('3250702', 'alto', 'estado', 'I', null, 'Fabricação de mobiliário para uso médico, cirúrgico, odontológico e de laboratório'),
  ('3250703', 'alto', 'estado', 'I', null, 'Fabricação de aparelhos e utensílios para correção de defeitos físicos e aparelhos ortopédicos em geral sob encomenda'),
  ('3250704', 'alto', 'estado', 'I', null, 'Fabricação de aparelhos e utensílios para correção de defeitos físicos e aparelhos ortopédicos em geral, exceto sob encomenda'),
  ('3250705', 'alto', 'estado', 'I', null, 'Fabricação de materiais para medicina e odontologia'),
  ('3250709', 'alto', 'municipio', 'I', null, 'Serviço de laboratório óptico'),
  ('3600602', 'alto', 'municipio', 'I', null, 'Distribuição de água por caminhões'),
  ('4639702', 'alto', 'estado', 'I', null, 'Comércio atacadista de produtos alimentícios em geral, com atividade de fracionamento e acondicionamento associada'),
  ('4644301', 'alto', 'estado', 'I', null, 'Comércio atacadista de medicamentos e drogas de uso humano'),
  ('4645101', 'alto', 'estado', 'I', null, 'Comércio atacadista de instrumentos e materiais para uso médico, cirúrgico, hospitalar e de laboratórios'),
  ('4645102', 'alto', 'estado', 'I', null, 'Comércio atacadista de próteses e artigos de ortopedia'),
  ('4645103', 'alto', 'estado', 'I', null, 'Comércio atacadista de produtos odontológicos'),
  ('4646001', 'alto', 'estado', 'I', null, 'Comércio atacadista de cosméticos e produtos de perfumaria'),
  ('4646002', 'alto', 'estado', 'I', null, 'Comércio atacadista de produtos de higiene pessoal'),
  ('4649408', 'alto', 'estado', 'I', null, 'Comércio atacadista de produtos de higiene, limpeza e conservação domiciliar'),
  ('4649409', 'alto', 'estado', 'I', null, 'Comércio atacadista de produtos de higiene, limpeza e conservação domiciliar, com atividade de fracionamento e acondicionamento associada'),
  ('4771701', 'alto', 'municipio', 'I', null, 'Comércio varejista de produtos farmacêuticos, sem manipulação de fórmulas'),
  ('4771702', 'alto', 'estado', 'I', null, 'Comércio varejista de produtos farmacêuticos, com manipulação de fórmulas'),
  ('4771703', 'alto', 'municipio', 'I', null, 'Comércio varejista de produtos farmacêuticos homeopáticos'),
  ('5620101', 'alto', 'municipio', 'I', null, 'Fornecimento de alimentos preparados preponderantemente para empresas'),
  ('8122200', 'alto', 'municipio', 'I', null, 'Imunização e controle de pragas urbanas'),
  ('8511200', 'alto', 'municipio', 'I', null, 'Educação infantil - creche'),
  ('8610101', 'alto', 'estado', 'I', null, 'Atividades de atendimento hospitalar, exceto pronto socorro e unidades para atendimento a urgências'),
  ('8610102', 'alto', 'estado', 'I', null, 'Atividades de atendimento em pronto socorro e unidades hospitalares para atendimento a urgências'),
  ('8621601', 'alto', 'estado', 'I', null, 'Uti móvel'),
  ('8621602', 'alto', 'municipio', 'I', null, 'Serviços móveis de atendimento a urgências, exceto por UTI móvel'),
  ('8630501', 'alto', 'estado', 'I', null, 'Atividade médica ambulatorial com recursos para realização de procedimentos cirúrgicos'),
  ('8630502', 'alto', 'municipio', 'I', null, 'Atividade médica ambulatorial com recursos para realização de exames complementares'),
  ('8630504', 'alto', 'municipio', 'I', null, 'Atividade odontológica'),
  ('8630506', 'alto', 'municipio', 'I', null, 'Serviços de vacinação e imunização humana'),
  ('8630507', 'alto', 'estado', 'I', null, 'Atividades de reprodução humana assistida'),
  ('8640201', 'alto', 'estado', 'I', null, 'Laboratórios de anatomia patológica e citológica'),
  ('8640202', 'alto', 'municipio', 'I', null, 'Laboratórios clínicos'),
  ('8640203', 'alto', 'estado', 'I', null, 'Serviços de diálise e nefrologia'),
  ('8640204', 'alto', 'estado', 'I', null, 'Serviços de tomografia'),
  ('8640205', 'alto', 'estado', 'I', null, 'Serviços de diagnóstico por imagem com uso de radiação ionizante, exceto tomografia'),
  ('8640206', 'alto', 'estado', 'I', null, 'Serviços de ressonância magnética'),
  ('8640207', 'alto', 'municipio', 'I', null, 'Serviços de diagnóstico por imagem sem uso de radiação ionizante, exceto ressonância magnética'),
  ('8640208', 'alto', 'municipio', 'I', null, 'Serviços de diagnóstico por registro gráfico - ECG, EEG e outros exames análogos'),
  ('8640209', 'alto', 'estado', 'I', null, 'Serviços de diagnóstico por métodos ópticos - endoscopia e outros exames análogos'),
  ('8640210', 'alto', 'estado', 'I', null, 'Serviços de quimioterapia'),
  ('8640211', 'alto', 'estado', 'I', null, 'Serviços de radioterapia'),
  ('8640212', 'alto', 'estado', 'I', null, 'Serviços de hemoterapia'),
  ('8640213', 'alto', 'estado', 'I', null, 'Serviços de litotripcia'),
  ('8640214', 'alto', 'estado', 'I', null, 'Serviços de bancos de células e tecidos humanos'),
  ('8640299', 'alto', 'estado', 'I', null, 'Atividades de serviços de complementação diagnóstica e terapêutica não especificadas anteriormente'),
  ('8650007', 'alto', 'estado', 'I', null, 'Atividades de terapia de nutrição enteral e parenteral'),
  ('8690902', 'alto', 'estado', 'I', null, 'Atividades de banco de leite humano'),
  ('8711501', 'alto', 'municipio', 'I', null, 'Clínicas e residências geriátricas'),
  ('8711502', 'alto', 'municipio', 'I', null, 'Instituições de longa permanência para idosos'),
  ('8711503', 'alto', 'municipio', 'I', null, 'Atividades de assistência a deficientes físicos, imunodeprimidos e convalescentes'),
  ('8712300', 'alto', 'municipio', 'I', null, 'Atividades de fornecimento de infraestrutura de apoio e assistência a paciente no domicílio'),
  ('8720499', 'alto', 'estado', 'I', null, 'Atividades de assistência psicossocial e à saúde a portadores de distúrbios psíquicos, deficiência mental e dependência química e grupos similares não especificadas anteriormente'),
  ('8730101', 'alto', 'municipio', 'I', null, 'Orfanatos'),
  ('8730199', 'alto', 'municipio', 'I', null, 'Atividades de assistência social prestadas em residências coletivas e particulares não especificadas anteriormente'),
  ('9603305', 'alto', 'municipio', 'I', null, 'Serviços de somatoconservação'),
  ('9609206', 'alto', 'municipio', 'I', null, 'Serviços de tatuagem e colocação de piercing'),
  ('1091102', 'medio', 'municipio', 'II', null, 'Fabricação de produtos de padaria e confeitaria com predominância  de produção própria'),
  ('3250706', 'medio', 'municipio', 'II', null, 'Serviços de prótese dentária'),
  ('3702900', 'medio', 'municipio', 'II', null, 'Atividades relacionadas a esgoto, exceto a gestão de redes'),
  ('3811400', 'medio', 'municipio', 'II', null, 'Coleta de resíduos não perigosos'),
  ('3812200', 'medio', 'estado', 'II', null, 'Coleta de resíduos perigosos'),
  ('3821100', 'medio', 'municipio', 'II', null, 'Tratamento e disposição de resíduos não perigosos'),
  ('3822000', 'medio', 'estado', 'II', null, 'Tratamento e disposição de resíduos perigosos'),
  ('4621400', 'medio', 'municipio', 'II', null, 'Comércio atacadista de café em grão'),
  ('4622200', 'medio', 'municipio', 'II', null, 'Comércio atacadista de soja'),
  ('4623105', 'medio', 'municipio', 'II', null, 'Comércio atacadista de cacau'),
  ('4631100', 'medio', 'municipio', 'II', null, 'Comércio atacadista de leite e laticínios'),
  ('4632001', 'medio', 'municipio', 'II', null, 'Comércio atacadista de cereais e leguminosas beneficiados'),
  ('4632002', 'medio', 'municipio', 'II', null, 'Comércio atacadista de farinhas, amidos e féculas'),
  ('4633801', 'medio', 'municipio', 'II', null, 'Comércio atacadista de frutas, verduras, raízes, tubérculos, hortaliças e legumes frescos'),
  ('4633802', 'medio', 'municipio', 'II', null, 'Comércio atacadista de aves vivas e ovos'),
  ('4634601', 'medio', 'municipio', 'II', null, 'Comércio atacadista de carnes bovinas e suínas e derivados'),
  ('4634603', 'medio', 'municipio', 'II', null, 'Comércio atacadista de pescados e frutos do mar'),
  ('4634699', 'medio', 'municipio', 'II', null, 'Comércio atacadista de carnes e derivados de outros animais'),
  ('4635401', 'medio', 'municipio', 'II', null, 'Comércio atacadista de água mineral'),
  ('4635402', 'medio', 'municipio', 'II', null, 'Comércio atacadista de cerveja, chope e refrigerante'),
  ('4635499', 'medio', 'estado', 'II', null, 'Comércio atacadista de bebidas não especificadas anteriormente'),
  ('4637101', 'medio', 'municipio', 'II', null, 'Comércio atacadista de café torrado, moído e solúvel'),
  ('4637102', 'medio', 'municipio', 'II', null, 'Comércio atacadista de açúcar'),
  ('4637103', 'medio', 'municipio', 'II', null, 'Comércio atacadista de óleos e gorduras'),
  ('4637104', 'medio', 'municipio', 'II', null, 'Comércio atacadista de pães, bolos, biscoitos e similares'),
  ('4637105', 'medio', 'municipio', 'II', null, 'Comércio atacadista de massas alimentícias'),
  ('4637106', 'medio', 'municipio', 'II', null, 'Comércio atacadista de sorvetes'),
  ('4637107', 'medio', 'municipio', 'II', null, 'Comércio atacadista de chocolates, confeitos, balas, bombons e semelhantes'),
  ('4637199', 'medio', 'municipio', 'II', null, 'Comércio atacadista especializado em outros produtos alimentícios não especificados anteriormente'),
  ('4639701', 'medio', 'municipio', 'II', null, 'Comércio atacadista de produtos alimentícios em geral'),
  ('4691500', 'medio', 'municipio', 'II', null, 'Comércio atacadista de mercadorias em geral, com predominância de produtos alimentícios'),
  ('4711301', 'medio', 'municipio', 'II', null, 'Comércio varejista de mercadorias em geral, com predominância de produtos alimentícios   hipermercados'),
  ('4711302', 'medio', 'municipio', 'II', null, 'Comércio varejista de mercadorias em geral, com predominância de produtos alimentícios - supermercados'),
  ('4712100', 'medio', 'municipio', 'II', null, 'Comércio varejista de mercadorias em geral, com predominância de produtos alimentícios - minimercados, mercearias e armazéns'),
  ('4721102', 'medio', 'municipio', 'II', null, 'Padaria e confeitaria com predominância de revenda'),
  ('4721103', 'medio', 'municipio', 'II', null, 'Comércio varejista de laticínios e frios'),
  ('4721104', 'medio', 'municipio', 'II', null, 'Comércio varejista de doces, balas, bombons e semelhantes'),
  ('4722901', 'medio', 'municipio', 'II', null, 'Comércio varejista de carnes - açougues'),
  ('4722902', 'medio', 'municipio', 'II', null, 'Peixaria'),
  ('4723700', 'medio', 'municipio', 'II', null, 'Comércio varejista de bebidas'),
  ('4724500', 'medio', 'municipio', 'II', null, 'Comércio varejista de hortifrutigranjeiros'),
  ('4729602', 'medio', 'municipio', 'II', null, 'Comércio varejista de mercadorias em lojas de conveniência'),
  ('4729699', 'medio', 'municipio', 'II', null, 'Comércio varejista de produtos alimentícios em geral ou especializado em produtos alimentícios não especificados anteriormente'),
  ('4772500', 'medio', 'municipio', 'II', null, 'Comércio varejista de cosméticos, produtos de perfumaria e de higiene pessoal'),
  ('4773300', 'medio', 'municipio', 'II', null, 'Comércio varejista de artigos médicos e ortopédicos'),
  ('4774100', 'medio', 'municipio', 'II', null, 'Comércio varejista de artigos de óptica'),
  ('4789005', 'medio', 'municipio', 'II', null, 'Comércio varejista de produtos saneantes domissanitários'),
  ('4789099', 'medio', 'municipio', 'II', null, 'Comércio varejista de outros produtos não especificados anteriormente'),
  ('5510801', 'medio', 'municipio', 'II', null, 'Hotéis'),
  ('5510802', 'medio', 'municipio', 'II', null, 'Apart hotéis'),
  ('5510803', 'medio', 'municipio', 'II', null, 'Motéis'),
  ('5590601', 'medio', 'municipio', 'II', null, 'Albergues, exceto assistenciais'),
  ('5590603', 'medio', 'municipio', 'II', null, 'Pensões(alojamento)'),
  ('5590699', 'medio', 'municipio', 'II', null, 'Outros alojamentos não especificados anteriormente'),
  ('5611201', 'medio', 'municipio', 'II', null, 'Restaurantes e similares'),
  ('5611202', 'medio', 'municipio', 'II', null, 'Bares e outros estabelecimentos especializados em servir bebidas'),
  ('5611204', 'medio', 'municipio', 'II', null, 'Bares e outros estabelecimentos especializados em servir bebidas, sem entretenimento (substitui 5611-2/02)'),
  ('5611205', 'medio', 'municipio', 'II', null, 'Bares e outros estabelecimentos especializados em servir bebidas, com entretenimento (substitui 5611-2/02)'),
  ('5611203', 'medio', 'municipio', 'II', null, 'Lanchonetes, casas de chá, de sucos e similares'),
  ('5612100', 'medio', 'municipio', 'II', null, 'Serviços ambulantes de alimentação'),
  ('5620102', 'medio', 'municipio', 'II', null, 'Serviços de alimentação para eventos e recepções - bufê'),
  ('5620103', 'medio', 'municipio', 'II', null, 'Cantinas - serviços de alimentação privativos'),
  ('5620104', 'medio', 'municipio', 'II', null, 'Fornecimento de alimentos preparados preponderantemente para consumo domiciliar'),
  ('7729203', 'medio', 'municipio', 'II', null, 'Aluguel de material médico'),
  ('8512100', 'medio', 'municipio', 'II', null, 'Educação infantil - préescola'),
  ('8513900', 'medio', 'municipio', 'II', null, 'Ensino fundamental'),
  ('8591100', 'medio', 'municipio', 'II', null, 'Ensino de esportes'),
  ('8599699', 'medio', 'municipio', 'II', null, 'Outras atividades de ensino não especificadas anteriormente'),
  ('8622400', 'medio', 'municipio', 'II', null, 'Serviços de remoção de pacientes, exceto os serviços móveis de atendimento a urgências'),
  ('8650002', 'medio', 'municipio', 'II', null, 'Atividades de profissionais da nutrição'),
  ('8650003', 'medio', 'municipio', 'II', null, 'Atividades de psicologia e psicanálise'),
  ('8650004', 'medio', 'municipio', 'II', null, 'Atividades de fisioterapia'),
  ('8650005', 'medio', 'municipio', 'II', null, 'Atividades de terapia ocupacional'),
  ('8650006', 'medio', 'municipio', 'II', null, 'Atividades de fonoaudiologia'),
  ('8690901', 'medio', 'municipio', 'II', null, 'Atividades de práticas integrativas e complementares em saúde humana'),
  ('8690903', 'medio', 'municipio', 'II', null, 'Atividades de acupuntura'),
  ('8690904', 'medio', 'municipio', 'II', null, 'Atividades de podologia'),
  ('8711504', 'medio', 'municipio', 'II', null, 'Centros de apoio a pacientes com câncer e com AIDS'),
  ('8711505', 'medio', 'municipio', 'II', null, 'Condomínios residenciais para idosos'),
  ('8720401', 'medio', 'municipio', 'II', null, 'Atividades de centros de assistência psicossocial'),
  ('8800600', 'medio', 'municipio', 'II', null, 'Serviços de assistência social sem alojamento'),
  ('9312300', 'medio', 'municipio', 'II', null, 'Clubes sociais, esportivos e similares'),
  ('9313100', 'medio', 'municipio', 'II', null, 'Atividades de condicionamento físico'),
  ('9321200', 'medio', 'municipio', 'II', null, 'Parques de diversão e parques temáticos'),
  ('9602501', 'medio', 'municipio', 'II', null, 'Cabeleireiros, manicure e pedicure'),
  ('9603301', 'medio', 'municipio', 'II', null, 'Gestão e manutenção de cemitérios'),
  ('9603302', 'medio', 'municipio', 'II', null, 'Serviços de cremação'),
  ('9603303', 'medio', 'municipio', 'II', null, 'Serviços de sepultamento'),
  ('9603304', 'medio', 'municipio', 'II', null, 'Serviços de funerárias'),
  ('9603399', 'medio', 'municipio', 'II', null, 'Atividades funerárias e serviços relacionados não especificados anteriormente'),
  ('9609205', 'medio', 'municipio', 'II', null, 'Atividades de sauna e banhos'),
  ('9609207', 'medio', 'municipio', 'II', null, 'Alojamento de animais domésticos'),
  ('1031700', 'medio', 'estado', 'III', '{1}', 'Fabricação de conservas de frutas'),
  ('1032599', 'medio', 'estado', 'III', '{1}', 'Fabricação de conservas de legumes e outros vegetais, exceto palmito'),
  ('1043100', 'medio', 'estado', 'III', '{2}', 'Fabricação de margarina e outras gorduras vegetais e de óleos não comestíveis de animais'),
  ('1061901', 'medio', 'estado', 'III', '{3}', 'Beneficiamento de arroz'),
  ('1063500', 'medio', 'municipio', 'III', '{1}', 'Fabricação de farinha de mandioca e derivados'),
  ('1064300', 'medio', 'estado', 'III', '{1}', 'Fabricação de farinha de milho e derivados, exceto óleos de milho'),
  ('1065101', 'medio', 'estado', 'III', '{4}', 'Fabricação de amidos e féculas de vegetais'),
  ('1069400', 'medio', 'estado', 'III', '{1}', 'Moagem e fabricação de produtos de origem vegetal não especificados anteriormente'),
  ('1071600', 'medio', 'estado', 'III', '{1}', 'Fabricação de açúcar em bruto'),
  ('1081301', 'medio', 'estado', 'III', '{1}', 'Beneficiamento de café'),
  ('1092900', 'medio', 'estado', 'III', '{1}', 'Fabricação de biscoitos e bolachas'),
  ('1093701', 'medio', 'estado', 'III', '{1}', 'Fabricação de produtos derivados do cacau e de chocolates'),
  ('1093702', 'medio', 'estado', 'III', '{1}', 'Fabricação de frutas cristalizadas, balas e semelhantes'),
  ('1094500', 'medio', 'estado', 'III', '{1}', 'Fabricação de massas alimentícias'),
  ('1095300', 'medio', 'estado', 'III', '{5}', 'Fabricação de especiarias, molhos, temperos e condimentos'),
  ('1096100', 'medio', 'municipio', 'III', '{1}', 'Fabricação de alimentos e pratos prontos'),
  ('1099604', 'medio', 'municipio', 'III', '{6}', 'Fabricação de gelo comum'),
  ('1099605', 'medio', 'estado', 'III', '{1}', 'Fabricação de produtos para infusão (chá, mate, etc.)'),
  ('1122403', 'medio', 'estado', 'III', '{1}', 'Fabricação de refrescos, xaropes e pós para refrescos, exceto refrescos de frutas'),
  ('1731100', 'medio', 'estado', 'III', '{7}', 'Fabricação de embalagens de papel'),
  ('1732000', 'medio', 'estado', 'III', '{8}', 'Fabricação de embalagens de cartolina e papel cartão'),
  ('1733800', 'medio', 'estado', 'III', '{8}', 'Fabricação de chapas e de embalagens de papelão ondulado'),
  ('2014200', 'medio', 'estado', 'III', '{9}', 'Fabricação de gases industriais'),
  ('2019399', 'medio', 'estado', 'III', '{10}', 'Fabricação de outros produtos químicos inorgânicos não especificados anteriormente'),
  ('2029100', 'medio', 'estado', 'III', '{10}', 'Fabricação de produtos químicos orgânicos não especificados anteriormente'),
  ('2071100', 'medio', 'estado', 'III', '{11,12}', 'Fabricação de tintas, vernizes, esmaltes e lacas'),
  ('2091600', 'medio', 'estado', 'III', '{13,14}', 'Fabricação de adesivos e selantes'),
  ('2093200', 'medio', 'estado', 'III', '{15}', 'Fabricação de aditivos de uso industrial'),
  ('2219600', 'medio', 'estado', 'III', '{16,17}', 'Fabricação de artefatos de borracha não especificados anteriormente'),
  ('2222600', 'medio', 'estado', 'III', '{18}', 'Fabricação de embalagens de material plástico'),
  ('2312500', 'medio', 'estado', 'III', '{19}', 'Fabricação de embalagens de vidro'),
  ('2341900', 'medio', 'estado', 'III', '{20}', 'Fabricação de produtos cerâmicos refratários'),
  ('2349499', 'medio', 'estado', 'III', '{21}', 'Fabricação de produtos cerâmicos não refratários não especificados anteriormente'),
  ('2591800', 'medio', 'estado', 'III', '{22}', 'Fabricação de embalagens metálicas'),
  ('2829199', 'medio', 'estado', 'III', '{23,24,25}', 'Fabricação de outras máquinas e equipamentos de uso geral não especificados anteriormente, peças e acessórios'),
  ('3092000', 'medio', 'estado', 'III', '{26}', 'Fabricação de bicicletas e triciclos não motorizados, peças e acessórios'),
  ('3250707', 'medio', 'municipio', 'III', '{27}', 'Fabricação de artigos ópticos'),
  ('3291400', 'medio', 'municipio', 'III', '{28}', 'Fabricação de escovas, pincéis e vassouras'),
  ('3292202', 'medio', 'estado', 'III', '{29}', 'Fabricação de equipamentos e acessórios para segurança pessoal e profissional'),
  ('3299006', 'medio', 'municipio', 'III', '{30}', 'Fabricação de velas, inclusive decorativas'),
  ('4632003', 'medio', 'municipio', 'III', '{31}', 'Comércio atacadista de cereais e leguminosas beneficiados, farinhas, amidos e féculas, com atividade de fracionamento e acondicionamento associada'),
  ('4635403', 'medio', 'estado', 'III', '{32}', 'Comércio atacadista de bebidas com atividade de fracionamento e acondicionamento associada'),
  ('4664800', 'medio', 'estado', 'III', '{33}', 'Comércio atacadista de máquinas, aparelhos e equipamentos para uso odonto médico hospitalar; partes e peças'),
  ('4930201', 'medio', 'estado', 'III', '{34}', 'Transporte rodoviário de carga, exceto produtos perigosos e mudanças, municipal'),
  ('4930202', 'medio', 'estado', 'III', '{34}', 'Transporte rodoviário de carga, exceto produtos perigosos e mudanças, intermunicipal, interestadual e internacional'),
  ('5211701', 'medio', 'estado', 'III', '{35}', 'Armazéns gerais - emissão de warrant'),
  ('5211799', 'medio', 'estado', 'III', '{35}', 'Depósitos de mercadorias para terceiros, exceto armazéns gerais e guarda móveis'),
  ('6203100', 'medio', 'estado', 'III', '{36}', 'Desenvolvimento e licenciamento de programas de computador não customizáveis'),
  ('7120100', 'medio', 'estado', 'III', '{37}', 'Testes e análises técnicas'),
  ('7500100', 'medio', 'municipio', 'III', '{38}', 'Atividades veterinárias'),
  ('8129000', 'medio', 'municipio', 'III', '{39,40,41,42,43,44}', 'Atividades de limpeza não especificadas anteriormente'),
  ('8292000', 'medio', 'estado', 'III', '{45}', 'Envasamento e empacotamento sob contrato'),
  ('8630503', 'medio', 'municipio', 'III', '{46}', 'Atividade médica ambulatorial restrita a consultas'),
  ('8630599', 'medio', 'estado', 'III', '{46}', 'Atividades de atenção ambulatorial não especificadas anteriormente'),
  ('8650001', 'medio', 'municipio', 'III', '{46}', 'Atividades de enfermagem'),
  ('8650099', 'medio', 'estado', 'III', '{46}', 'Atividades de profissionais da área de saúde não especificadas anteriormente'),
  ('8690999', 'medio', 'estado', 'III', '{46}', 'Outras atividades de atenção à saúde humana não especificadas anteriormente'),
  ('9601701', 'medio', 'estado', 'III', '{47}', 'Lavanderias'),
  ('9602502', 'medio', 'municipio', 'III', '{46}', 'Atividades de estética e outros serviços de cuidados com a beleza'),
  ('9609299', 'medio', 'estado', 'III', '{46}', 'Outras atividades de serviços pessoais não especificadas anteriormente');

update public.cnae_risco set fonte = 'Resolução CIB/MA nº 88/2020, Anexo ' || anexo where fonte is null;

-- Anexo IV: perguntas que definem o risco das atividades do Anexo III
-- (resposta positiva = risco alto; negativa = risco médio)
insert into public.cnae_perguntas (numero, pergunta) values
  (1,  'O resultado do exercício da atividade econômica será diferente de produto artesanal?'),
  (2,  'O produto fabricado será comestível?'),
  (3,  'O beneficiamento do produto será industrial?'),
  (4,  'O polvilho, resultado do exercício da atividade econômica, será diferente de produto artesanal?'),
  (5,  'O resultado do exercício da atividade econômica será diferente de especiaria ou condimento desidratado produzido artesanalmente?'),
  (6,  'O gelo fabricado será para consumo humano ou entrará em contato com alimentos e bebidas?'),
  (7,  'O produto se destina a entrar em contato com alimento ou será usado para embalar produto a ser esterilizado?'),
  (8,  'O produto se destina a entrar em contato com alimento ou produto para saúde?'),
  (9,  'O gás fabricado será usado para fim terapêutico?'),
  (10, 'O resultado do exercício da atividade será produto de uso ou aplicação como aditivo de alimentos?'),
  (11, 'O resultado do exercício da atividade será utilizado para o revestimento interno de embalagens que entram em contato com alimentos?'),
  (12, 'O resultado do exercício da atividade serão tintas, vernizes, esmaltes, lacas, pigmentos e/ou corantes que utilizam precursores no processo de síntese química nestes compostos?'),
  (13, 'O resultado do exercício da atividade será utilizado para o revestimento interno de embalagens que entram em contato com alimentos?'),
  (14, 'O resultado do exercício da atividade serão adesivos, colas, decalques e selantes para uso industrial e doméstico de origem animal, vegetal e sintética que utilizam precursores no processo de síntese química destes compostos?'),
  (15, 'O resultado do exercício da atividade será aditivo alimentar ou insumo farmacêutico ou insumo para cosméticos, perfumes e produto de higiene ou insumo para indústria de produto para saúde ou insumo para saneantes?'),
  (16, 'Haverá a fabricação de preservativos?'),
  (17, 'Haverá a fabricação de luvas para procedimentos médicos, odontológicos ou hospitalares?'),
  (18, 'O resultado do exercício da atividade será embalagem de material plástico que entra em contato com alimento e/ou para diagnóstico de uso in vitro ou produto não estéril indicado para apoio a procedimentos de saúde?'),
  (19, 'Haverá a fabricação de embalagens de vidro que entram em contato com alimento?'),
  (20, 'Haverá a fabricação de produtos refratários utilizados como embalagem que entra em contato com alimento?'),
  (21, 'Haverá a fabricação de produtos cerâmicos não refratários utilizados como embalagem que entram em contato com alimento?'),
  (22, 'Haverá a fabricação de embalagens metálicas que entram em contato com alimento?'),
  (23, 'Haverá fabricação de aparelhos ou suas partes, equipamentos ou acessórios de uso ou de aplicação médica, hospitalar, odontológica ou laboratorial destinadas ao diagnóstico, prevenção, apoio, tratamento ou reabilitação da saúde, inclusive os de educação física, embelezamento e correção estética?'),
  (24, 'Haverá a fabricação de equipamentos ou aparelhos de uso ou aplicação médica, hospitalar, odontológica ou laboratorial destinadas ao diagnóstico, prevenção, apoio, tratamento ou reabilitação da saúde, inclusive os de educação física, embelezamento e correção estética?'),
  (25, 'Haverá a fabricação de esterilizadores para laboratórios, hospitais ou outros fins?'),
  (26, 'Haverá a fabricação de triciclos não motorizados, peças e acessórios que serão utilizados como produtos para saúde?'),
  (27, 'Haverá fabricação de produto para saúde?'),
  (28, 'Haverá no exercício a fabricação de escova dental?'),
  (29, 'Haverá no exercício da atividade a fabricação de artefatos de tecido não tecido para uso odonto-médico-hospitalar?'),
  (30, 'Haverá no exercício da atividade a fabricação de velas, sebo e/ou estearina utilizadas como cosmético ou saneante?'),
  (31, 'Haverá no exercício da atividade a realização de fracionamento, acondicionamento, embalagem e/ou rotulagem, consideradas etapas do processo produtivo?'),
  (32, 'Haverá a realização de atividade de engarrafamento e/ou rotulagem, consideradas etapas do processo produtivo, de água mineral?'),
  (33, 'O resultado do exercício da atividade compreenderá a comercialização de produtos para a saúde?'),
  (34, 'Haverá no exercício da atividade o transporte e/ou armazenamento de medicamento, cosmético, perfume, produto de higiene, saneante, produto para saúde, sangue, produtos que necessitam de condições especiais de temperatura e umidade?'),
  (35, 'Haverá, no exercício da atividade, o armazenamento de medicamento, cosmético, perfume, produto de higiene, saneante, produto para saúde, sangue e/ou produtos que necessitem de condições especiais de temperatura e umidade?'),
  (36, 'Haverá o desenvolvimento de softwares que realizam ou influenciam diretamente no diagnóstico, monitoramento, terapia (tratamento) para a saúde?'),
  (37, 'Haverá no exercício da atividade a análise de produto sujeito à Vigilância Sanitária?'),
  (38, 'O resultado do exercício da atividade incluirá a comercialização e/ou uso de medicamentos controlados e/ou equipamentos de diagnóstico por imagem?'),
  (39, 'Haverá no exercício da atividade o procedimento de esterilização de produtos relacionados à saúde?'),
  (40, 'Haverá a prestação de serviços de reprocessamento por gás óxido de etileno (E.T.O) ou suas misturas?'),
  (41, 'Haverá a prestação de serviços de esterilização por gás óxido de etileno ou suas misturas em hospital ou entidade a ele assemelhada?'),
  (42, 'Haverá a prestação de serviços de irradiação de alimentos por radiação ionizante?'),
  (43, 'Haverá a prestação de serviços de esterilização através de óxido de etileno (E.T.O) ou radiação ionizante?'),
  (44, 'Haverá a prestação de serviços de eliminação de micro-organismos nocivos por meio de esterilização em equipamentos médico-hospitalares e/ou outros?'),
  (45, 'Haverá, no exercício da atividade, o envasamento, fracionamento e/ou empacotamento de produtos relacionados a saúde, tais como: engarrafamento de produtos líquidos, incluindo alimentos e bebidas, empacotamento de sólidos, envasamento em aerossóis ou empacotamento de preparados farmacêuticos?'),
  (46, 'Haverá no exercício da atividade a realização de procedimentos invasivos?'),
  (47, 'O exercício da atividade compreenderá lavanderia, autônoma e independente de outro estabelecimento, que processa roupa hospitalar?')
on conflict (numero) do update set pergunta = excluded.pergunta;

-- competência de um CNAE: ajuste do município > prefixo mais específico do padrão > município
create or replace function public.competencia_cnae(p_municipio uuid, p_cnae text)
returns text language sql stable set search_path = public as $$
  select coalesce(
    (select competencia from cnae_risco_municipio where municipio_id = p_municipio and cnae = p_cnae),
    (select competencia from cnae_risco where p_cnae like prefixo || '%' order by length(prefixo) desc limit 1),
    'municipio'
  )
$$;

-- ---------------------------------------------------------------------
-- 2. Estabelecimento: competência, porte e dados para o porte
-- ---------------------------------------------------------------------
alter table public.estabelecimentos
  add column if not exists competencia text not null default 'municipio'
    check (competencia in ('municipio', 'estado')),
  add column if not exists competencia_manual boolean not null default false,
  add column if not exists capital_social numeric(16,2),          -- da Receita (usado como investimento no porte)
  add column if not exists empregados int check (empregados >= 0), -- declarado ou constatado
  add column if not exists porte_visa text
    check (porte_visa in ('minimo', 'pequeno', 'medio', 'grande', 'excepcional'));  -- fixado pela VISA; null = calculado

-- Risco = maior risco entre as atividades.
-- Competência = Estado quando a atividade principal é estadual, ou quando todas as atividades
-- sujeitas são estaduais. Atividade secundária estadual sozinha não tira o estabelecimento do município.
create or replace function public.calcular_risco_estabelecimento() returns trigger
language plpgsql set search_path = public as $$
declare
  r risco := 'nao_sujeito'; c text; x risco;
  n_mun int := 0; n_est int := 0; principal_estadual boolean := false;
begin
  new.atualizado_em := now();
  foreach c in array (array[new.cnae_principal] || new.cnaes_secundarios) loop
    continue when c is null;
    x := risco_cnae(new.municipio_id, c);
    if risco_ordem(x) > risco_ordem(r) then r := x; end if;
    if x <> 'nao_sujeito' then
      if competencia_cnae(new.municipio_id, c) = 'estado' then
        n_est := n_est + 1;
        if c = new.cnae_principal then principal_estadual := true; end if;
      else
        n_mun := n_mun + 1;
      end if;
    end if;
  end loop;
  if not new.risco_manual then new.risco := r; end if;
  if not new.competencia_manual then
    new.competencia := case when principal_estadual or (n_est > 0 and n_mun = 0) then 'estado' else 'municipio' end;
  end if;
  return new;
end $$;

drop trigger if exists estabelecimentos_risco on public.estabelecimentos;
create trigger estabelecimentos_risco
  before insert or update of cnae_principal, cnaes_secundarios, risco_manual, risco, competencia_manual, competencia
  on public.estabelecimentos for each row execute function public.calcular_risco_estabelecimento();

-- recalcula risco e competência de todos com a lista oficial
update public.estabelecimentos set cnae_principal = cnae_principal;

-- ---------------------------------------------------------------------
-- 3. Unidade fiscal por ano e porte
-- ---------------------------------------------------------------------
alter table public.municipios
  add column if not exists unidade_fiscal_sigla text,  -- ex.: UFIM
  -- faixas de porte do Código Tributário, em ordem crescente; cada faixa traz o limite máximo de
  -- cada parâmetro e a última fica sem limite. Ex.: [{"porte":"minimo","area_m2":80,"investimento":2000,"empregados":2}, …]
  add column if not exists porte_faixas jsonb
    check (porte_faixas is null or jsonb_typeof(porte_faixas) = 'array');

create table if not exists public.unidades_fiscais (
  municipio_id uuid not null references public.municipios(id) on delete cascade,
  ano          int not null,
  valor        numeric(14,6) not null check (valor > 0),
  ato          text,                                 -- decreto que fixou o valor
  estimado     boolean not null default false,       -- calculado pelo índice, sem decreto conhecido
  observacao   text,
  primary key (municipio_id, ano)
);

-- valor da unidade fiscal no ano (o último fixado até ele); sem cadastro, 1
create or replace function public.valor_unidade_fiscal(p_municipio uuid, p_ano int default null)
returns numeric language sql stable set search_path = public as $$
  select coalesce(
    (select valor from unidades_fiscais
      where municipio_id = p_municipio
        and ano <= coalesce(p_ano, extract(year from now() at time zone 'America/Sao_Paulo')::int)
      order by ano desc limit 1),
    1)
$$;

-- posição da faixa (0 = menor) em que o valor cabe; acima de todos os limites, a última
create or replace function public.faixa_porte(p_faixas jsonb, p_campo text, p_valor numeric)
returns int language sql immutable as $$
  select coalesce(min(o - 1), jsonb_array_length(p_faixas) - 1)::int
    from jsonb_array_elements(p_faixas) with ordinality as x(el, o)
   where el ? p_campo and p_valor <= (el ->> p_campo)::numeric
$$;

-- porte pelo parâmetro que der o maior porte, entre os disponíveis (área, empregados, investimento)
create or replace function public.porte_calculado(p_municipio uuid, p_area numeric, p_empregados int, p_investimento numeric)
returns text language sql stable set search_path = public as $$
  select m.porte_faixas -> greatest(
           case when p_area > 0 then faixa_porte(m.porte_faixas, 'area_m2', p_area) end,
           case when p_empregados is not null then faixa_porte(m.porte_faixas, 'empregados', p_empregados) end,
           case when p_investimento > 0 then faixa_porte(m.porte_faixas, 'investimento', p_investimento) end
         ) ->> 'porte'
    from municipios m where m.id = p_municipio and m.porte_faixas is not null
$$;

-- ---------------------------------------------------------------------
-- 4. Taxas: regras por atividade, por porte e em unidade fiscal
--   tipo licenca / fiscalizacao: cobradas todo ano (cobranca = 'anual'). Para cada tipo vale
--     a regra cujo prefixo de CNAE é o mais específico para cada atividade; entre as atividades,
--     a de maior valor. Sem regra para nenhuma atividade, vale a regra "padrao" do tipo.
--   tipo evento: 2ª via, mudança de endereço etc. (cobradas quando acontecem)
--   tipo outra: modelo anterior, por risco e momento da cobrança
-- ---------------------------------------------------------------------
alter table public.taxas
  add column if not exists tipo text not null default 'outra'
    check (tipo in ('licenca', 'fiscalizacao', 'evento', 'outra')),
  add column if not exists em_unidade_fiscal boolean not null default false,
  add column if not exists cnaes text[] not null default '{}',   -- prefixos de CNAE a que a regra se aplica
  add column if not exists padrao boolean not null default false, -- regra do tipo quando nenhuma atividade tem regra própria
  add column if not exists valores_porte jsonb,                    -- {"minimo":70,"pequeno":100,…} quando calculo = por_porte
  add column if not exists tabela text,                            -- tabela do Código Tributário
  add column if not exists item text,                              -- item da tabela
  add column if not exists ordem int not null default 0;

alter table public.taxas drop constraint if exists taxas_calculo_check;
alter table public.taxas add constraint taxas_calculo_check check (calculo in ('fixo', 'por_m2', 'por_porte'));
alter table public.taxas drop constraint if exists taxas_porte_check;
alter table public.taxas add constraint taxas_porte_check
  check (calculo <> 'por_porte' or jsonb_typeof(valores_porte) = 'object');

-- item escolhido pela VISA para um estabelecimento (substitui o automático do mesmo tipo)
create table if not exists public.taxas_estabelecimento (
  estabelecimento_id uuid not null references public.estabelecimentos(id) on delete cascade,
  taxa_id            uuid not null references public.taxas(id) on delete cascade,
  municipio_id       uuid not null references public.municipios(id) on delete cascade,
  primary key (estabelecimento_id, taxa_id)
);

create or replace function public.taxas_devidas(p_estabelecimento uuid, p_ano int default null)
returns table (taxa_id uuid, tipo text, codigo text, descricao text, base_legal text, tabela text, item text,
               porte text, quantidade numeric, unidade text, valor numeric)
language plpgsql stable set search_path = public as $$
#variable_conflict use_column
declare
  e        estabelecimentos;
  v_uf     numeric;
  v_porte  text;
  v_renov  boolean;
  v_sigla  text;
  cn       text[];
begin
  select * into e from estabelecimentos where id = p_estabelecimento;
  if not found or e.risco = 'nao_sujeito' or e.competencia = 'estado' then return; end if;

  v_uf    := valor_unidade_fiscal(e.municipio_id, p_ano);
  v_porte := coalesce(e.porte_visa,
                      porte_calculado(e.municipio_id, e.area_m2, e.empregados, e.capital_social),
                      'minimo');
  v_renov := exists (select 1 from licencas l where l.estabelecimento_id = e.id);
  select coalesce(m.unidade_fiscal_sigla, 'UF') into v_sigla from municipios m where m.id = e.municipio_id;

  -- atividades que a VISA municipal licencia (sem nenhuma, todas: risco fixado à mão)
  select array_agg(c) into cn
    from unnest(array[e.cnae_principal] || e.cnaes_secundarios) c
   where c is not null and risco_cnae(e.municipio_id, c) <> 'nao_sujeito'
     and competencia_cnae(e.municipio_id, c) = 'municipio';
  if cn is null then
    select array_agg(c) into cn from unnest(array[e.cnae_principal] || e.cnaes_secundarios) c where c is not null;
  end if;
  cn := coalesce(cn, '{}');

  return query
  with regras as (
    select t.id, t.tipo, t.codigo, t.descricao, t.base_legal, t.tabela, t.item, t.ordem, t.cnaes, t.padrao,
           t.em_unidade_fiscal,
           case t.calculo when 'por_porte' then (t.valores_porte ->> v_porte)::numeric
                          when 'por_m2'    then t.valor * coalesce(e.area_m2, 0)
                          else t.valor end as qtd
      from taxas t
     where t.municipio_id = e.municipio_id and t.ativa and t.aplica_a = 'estabelecimento'
       and t.tipo in ('licenca', 'fiscalizacao') and t.cobranca = 'anual' and e.risco = any(t.riscos)
  ),
  fixadas as (
    select r.* from regras r
      join taxas_estabelecimento te on te.taxa_id = r.id and te.estabelecimento_id = e.id
  ),
  por_cnae as (
    select distinct on (x.c, r.tipo) r.*
      from unnest(cn) x(c)
      join regras r on exists (select 1 from unnest(r.cnaes) p where x.c like p || '%')
     order by x.c, r.tipo, (select max(length(p)) from unnest(r.cnaes) p where x.c like p || '%') desc, r.qtd desc
  ),
  escolhidas as (
    select distinct on (s.tipo) s.id, s.tipo, s.codigo, s.descricao, s.base_legal, s.tabela, s.item, s.ordem,
           s.cnaes, s.padrao, s.em_unidade_fiscal, s.qtd
      from (
        select f.*, 1 as fonte from fixadas f
        union all select p.*, 2 from por_cnae p
        union all select d.*, 3 from regras d where d.padrao
      ) s
     order by s.tipo, s.fonte, s.qtd desc
  ),
  anteriores as (
    select t.id, t.tipo, t.codigo, t.descricao, t.base_legal, t.tabela, t.item, t.ordem, t.cnaes, t.padrao,
           t.em_unidade_fiscal,
           case t.calculo when 'por_porte' then (t.valores_porte ->> v_porte)::numeric
                          when 'por_m2'    then t.valor * coalesce(e.area_m2, 0)
                          else t.valor end as qtd
      from taxas t
     where t.municipio_id = e.municipio_id and t.ativa and t.aplica_a = 'estabelecimento' and t.tipo = 'outra'
       and e.risco = any(t.riscos)
       and (t.cobranca = 'anual' or t.cobranca = case when v_renov then 'renovacao' else 'abertura' end)
  ),
  todas as (
    select * from escolhidas
    union all select * from anteriores
  )
  select s.id, s.tipo, s.codigo, s.descricao, s.base_legal, s.tabela, s.item, v_porte,
         s.qtd, case when s.em_unidade_fiscal then v_sigla else 'R$' end,
         round(s.qtd * case when s.em_unidade_fiscal then v_uf else 1 end, 2)
    from todas s
   where s.qtd is not null
   order by s.ordem, s.codigo;
end $$;

-- ---------------------------------------------------------------------
-- 5. Situação: nova "estadual" (licenciado pela SUVISA/SES-MA)
--   As views são recriadas porque estabelecimentos ganhou colunas.
-- ---------------------------------------------------------------------
drop view if exists public.v_panorama;
drop view if exists public.v_estabelecimentos;

create view public.v_estabelecimentos
with (security_invoker = true) as
with ult as (
  select distinct on (l.estabelecimento_id)
         l.estabelecimento_id, l.id as licenca_id, l.numero, l.ano, l.valida_ate, l.codigo_verificacao
    from public.licencas l
   where l.situacao = 'vigente' and l.estabelecimento_id is not null
   order by l.estabelecimento_id, l.valida_ate desc
),
den as (
  select estabelecimento_id, count(*)::int as denuncias_abertas
    from public.denuncias where situacao in ('aberta', 'apurando') and estabelecimento_id is not null
   group by 1
),
insp as (
  select distinct on (estabelecimento_id) estabelecimento_id, realizada_em, resultado, prazo_exigencias
    from public.inspecoes where estabelecimento_id is not null
   order by estabelecimento_id, realizada_em desc
),
base as (
  select e.*,
         m.dias_aviso_vencimento,
         ult.licenca_id, ult.numero as alvara_numero, ult.ano as alvara_ano, ult.valida_ate, ult.codigo_verificacao,
         coalesce(den.denuncias_abertas, 0) as denuncias_abertas,
         insp.realizada_em as ultima_inspecao_em, insp.resultado as ultima_inspecao_resultado,
         insp.prazo_exigencias,
         coalesce(e.porte_visa, public.porte_calculado(e.municipio_id, e.area_m2, e.empregados, e.capital_social))
           as porte_sanitario,
         case
           when e.risco = 'nao_sujeito' then 'nao_sujeito'
           when coalesce(e.situacao_receita, '02') <> '02' and (ult.valida_ate is null or ult.valida_ate < current_date) then 'encerrado'
           when e.competencia = 'estado' and (ult.valida_ate is null or ult.valida_ate < current_date) then 'estadual'
           when ult.valida_ate is null then 'sem_alvara'
           when ult.valida_ate < current_date then 'vencido'
           when ult.valida_ate < current_date + m.dias_aviso_vencimento then 'vencendo'
           else 'em_dia'
         end as situacao
    from public.estabelecimentos e
    join public.municipios m on m.id = e.municipio_id
    left join ult  on ult.estabelecimento_id = e.id
    left join den  on den.estabelecimento_id = e.id
    left join insp on insp.estabelecimento_id = e.id
)
select base.*,
       case when situacao in ('sem_alvara', 'vencido')
            then greatest(0, current_date - coalesce(valida_ate, data_abertura, current_date))
            else 0 end as dias_irregular,
       -- pontuação da fila: risco pesa mais; tempo irregular soma até 2 anos; denúncia aberta e
       -- exigência com prazo vencido puxam para cima
       case when situacao in ('sem_alvara', 'vencido', 'vencendo') then
         public.risco_ordem(risco) * 30
         + least(greatest(0, current_date - coalesce(valida_ate, data_abertura, current_date)) / 30, 24) * 2
         + denuncias_abertas * 25
         + case when prazo_exigencias < current_date and ultima_inspecao_resultado = 'com_exigencias' then 15 else 0 end
         + case when situacao = 'vencendo' then -20 else 0 end
       else 0 end as prioridade
  from base;

create view public.v_panorama
with (security_invoker = true) as
select municipio_id,
       count(*) filter (where coalesce(situacao_receita, '02') = '02')                as empresas_ativas,
       count(*) filter (where situacao not in ('nao_sujeito', 'encerrado', 'estadual')) as sujeitas,
       count(*) filter (where situacao = 'em_dia')                                     as em_dia,
       count(*) filter (where situacao = 'vencendo')                                   as vencendo,
       count(*) filter (where situacao = 'vencido')                                    as vencidas,
       count(*) filter (where situacao = 'sem_alvara')                                 as sem_alvara,
       count(*) filter (where situacao not in ('nao_sujeito', 'encerrado', 'estadual') and risco = 'alto')  as risco_alto,
       count(*) filter (where situacao not in ('nao_sujeito', 'encerrado', 'estadual') and risco = 'medio') as risco_medio,
       count(*) filter (where situacao not in ('nao_sujeito', 'encerrado', 'estadual') and risco = 'baixo') as risco_baixo,
       sum(denuncias_abertas)::int                                                     as denuncias_abertas,
       count(*) filter (where situacao = 'estadual')                                   as estaduais
  from public.v_estabelecimentos
 group by municipio_id;

-- Receita estimada por situação e risco (taxas anuais de cada estabelecimento sujeito)
create or replace function public.receita_estimada(p_municipio uuid, p_ano int default null)
returns table (situacao text, risco public.risco, estabelecimentos int, valor numeric)
language sql stable set search_path = public as $$
  select v.situacao, v.risco, count(distinct v.id)::int, coalesce(sum(t.valor), 0)
    from v_estabelecimentos v
    left join lateral taxas_devidas(v.id, p_ano) t on true
   where v.municipio_id = p_municipio
     and v.situacao in ('em_dia', 'vencendo', 'vencido', 'sem_alvara')
   group by 1, 2
$$;

-- ---------------------------------------------------------------------
-- 6. RLS e permissões
-- ---------------------------------------------------------------------
alter table public.cnae_perguntas        enable row level security;
alter table public.unidades_fiscais      enable row level security;
alter table public.taxas_estabelecimento enable row level security;

drop policy if exists cnae_perguntas_ler on public.cnae_perguntas;
create policy cnae_perguntas_ler on public.cnae_perguntas for select to authenticated using (true);

drop policy if exists unidades_fiscais_ler on public.unidades_fiscais;
create policy unidades_fiscais_ler on public.unidades_fiscais for select to authenticated
  using (municipio_id in (select public.meus_municipios()));
drop policy if exists unidades_fiscais_gerir on public.unidades_fiscais;
create policy unidades_fiscais_gerir on public.unidades_fiscais for all to authenticated
  using (public.tem_papel(municipio_id, '{admin,coordenacao}'))
  with check (public.tem_papel(municipio_id, '{admin,coordenacao}'));

drop policy if exists taxas_estabelecimento_ler on public.taxas_estabelecimento;
create policy taxas_estabelecimento_ler on public.taxas_estabelecimento for select to authenticated
  using (municipio_id in (select public.meus_municipios()));
drop policy if exists taxas_estabelecimento_gerir on public.taxas_estabelecimento;
create policy taxas_estabelecimento_gerir on public.taxas_estabelecimento for all to authenticated
  using (public.tem_papel(municipio_id, '{admin,coordenacao}'))
  with check (public.tem_papel(municipio_id, '{admin,coordenacao}'));

grant select on public.cnae_perguntas to authenticated;
grant select, insert, update, delete on public.unidades_fiscais, public.taxas_estabelecimento to authenticated;
grant all on public.cnae_perguntas, public.unidades_fiscais, public.taxas_estabelecimento to service_role;
grant select on public.v_estabelecimentos, public.v_panorama to authenticated;

revoke execute on function public.competencia_cnae(uuid, text), public.valor_unidade_fiscal(uuid, int),
  public.faixa_porte(jsonb, text, numeric), public.porte_calculado(uuid, numeric, int, numeric),
  public.taxas_devidas(uuid, int), public.receita_estimada(uuid, int) from public, anon;
grant execute on function public.competencia_cnae(uuid, text), public.valor_unidade_fiscal(uuid, int),
  public.faixa_porte(jsonb, text, numeric), public.porte_calculado(uuid, numeric, int, numeric),
  public.taxas_devidas(uuid, int), public.receita_estimada(uuid, int) to authenticated, service_role;

-- =====================================================================
-- Cururupu: taxas sanitárias do Código Tributário (LC nº 367/2014)
-- Rodar no SQL Editor do Supabase DEPOIS da migration 20261212000006.
-- Pode rodar de novo: atualiza o que já existe.
--
-- Fontes:
--   • Art. 126 e Tabelas XX (licença/alvará) e XXI (fiscalização), em UFIM
--   • Tabela XXII: porte pelo parâmetro de maior porte (área, investimento, empregados)
--   • Art. 526: UFIM = R$ 1,00 em 2015, reajustada todo ano pelo IGP-M, por decreto
--
-- Decisões de interpretação (podem ser mudadas na tabela taxas):
--   • Licença (Tab. XX) e fiscalização (Tab. XXI) se somam, na abertura e em cada renovação
--     (art. 122 V: a taxa é a soma de duas atividades; art. 126: "tabelas em anexo").
--   • Tab. XX: indústria (CNAE 10 a 33) 150; ambulante de alimentação 15; comércio e serviços
--     de saúde 90; demais atividades 20.
--   • Tab. XXI: item próprio da atividade quando existe; senão, item 25 (geral, por porte).
--     Com várias atividades, vale o item de maior valor (não soma).
--   • Itens sem CNAE próprio (clínica de estética, clínica odontológica, piscina pública…) a VISA
--     escolhe no estabelecimento (tabela taxas_estabelecimento).
--   • UFIM: não foi encontrado decreto publicado. Os valores de 2016 a 2026 são ESTIMADOS
--     (R$ 1,00 corrigido pelo IGP-M). Quando houver decreto, troque o valor e marque estimado = false.
-- =====================================================================
do $$
declare m uuid;
begin
  select id into m from public.municipios where slug = 'cururupu';
  if m is null then raise notice 'Município cururupu não encontrado; nada feito.'; return; end if;

  update public.municipios set
    unidade_fiscal_sigla = 'UFIM',
    porte_faixas = '[
      {"porte": "minimo",  "area_m2": 80,   "investimento": 2000,    "empregados": 2},
      {"porte": "pequeno", "area_m2": 200,  "investimento": 20000,   "empregados": 5},
      {"porte": "medio",   "area_m2": 1000, "investimento": 200000,  "empregados": 10},
      {"porte": "grande",  "area_m2": 4000, "investimento": 2000000, "empregados": 100},
      {"porte": "excepcional"}
    ]'::jsonb
  where id = m;

  insert into public.unidades_fiscais (municipio_id, ano, valor, ato, estimado, observacao) values
    (m, 2015, 1.000000, 'LC nº 367/2014, art. 526', false, 'Valor fixado no Código Tributário'),
    (m, 2016, 1.105443, null, true, 'R$ 1,00 corrigido pelo IGP-M de 2015 (10,54%)'),
    (m, 2017, 1.184932, null, true, 'Corrigido pelo IGP-M de 2016 (7,19%)'),
    (m, 2018, 1.178621, null, true, 'Corrigido pelo IGP-M de 2017 (-0,53%)'),
    (m, 2019, 1.267632, null, true, 'Corrigido pelo IGP-M de 2018 (7,55%)'),
    (m, 2020, 1.360397, null, true, 'Corrigido pelo IGP-M de 2019 (7,32%)'),
    (m, 2021, 1.675179, null, true, 'Corrigido pelo IGP-M de 2020 (23,14%)'),
    (m, 2022, 1.973236, null, true, 'Corrigido pelo IGP-M de 2021 (17,79%)'),
    (m, 2023, 2.080944, null, true, 'Corrigido pelo IGP-M de 2022 (5,46%)'),
    (m, 2024, 2.014805, null, true, 'Corrigido pelo IGP-M de 2023 (-3,18%)'),
    (m, 2025, 2.146497, null, true, 'Corrigido pelo IGP-M de 2024 (6,54%)'),
    (m, 2026, 2.124126, null, true, 'Corrigido pelo IGP-M de 2025 (-1,04%). IGP-M: FGV, série do Ipeadata')
  on conflict (municipio_id, ano) do update
    set valor = excluded.valor, ato = excluded.ato, estimado = excluded.estimado, observacao = excluded.observacao
    where public.unidades_fiscais.estimado;   -- não sobrescreve valor já confirmado por decreto

  -- taxas do modelo anterior (valores de referência do relatório técnico): desativadas
  update public.taxas set ativa = false
   where municipio_id = m and tipo = 'outra'
     and codigo in ('FISC-MEDIO', 'FISC-VEIC', 'ALVARA', 'PROJETO', 'ABERTURA', 'RENOVACAO');

  insert into public.taxas (municipio_id, codigo, tabela, item, ordem, tipo, descricao, base_legal, aplica_a,
                            cobranca, calculo, em_unidade_fiscal, valor, valores_porte, cnaes, padrao) values
  -- Tabela XX — Taxa de licença da Vigilância Sanitária (alvará)
  (m, 'XX-13.4', 'XX', '13.4', 11, 'licenca', 'Alvará sanitário — atividades industriais', 'LC nº 367/2014, art. 126, Tabela XX',
     'estabelecimento', 'anual', 'fixo', true, 150, null,
     '{10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32,33}', false),
  (m, 'XX-13.3', 'XX', '13.3', 12, 'licenca', 'Alvará sanitário — estabelecimento comercial de interesse da saúde', 'LC nº 367/2014, art. 126, Tabela XX',
     'estabelecimento', 'anual', 'fixo', true, 90, null, '{46,47,56,75,7729,86,1091102,1096100}', false),
  (m, 'XX-13.2', 'XX', '13.2', 13, 'licenca', 'Alvará sanitário — venda ambulante (anual)', 'LC nº 367/2014, art. 126, Tabela XX',
     'estabelecimento', 'anual', 'fixo', true, 15, null, '{5612}', false),
  (m, 'XX-13.6', 'XX', '13.6', 14, 'licenca', 'Alvará sanitário — demais atividades sujeitas à Vigilância Sanitária', 'LC nº 367/2014, art. 126, Tabela XX',
     'estabelecimento', 'anual', 'fixo', true, 20, null, '{}', true),
  (m, 'XX-13.1', 'XX', '13.1', 31, 'evento', 'Alvará sanitário — venda ambulante até 30 dias', 'LC nº 367/2014, art. 126, Tabela XX',
     'estabelecimento', 'por_evento', 'fixo', true, 3, null, '{}', false),
  (m, 'XX-13.5', 'XX', '13.5', 32, 'evento', '2ª via de alvará sanitário', 'LC nº 367/2014, art. 126, Tabela XX',
     'estabelecimento', 'por_evento', 'fixo', true, 20, null, '{}', false),

  -- Tabela XXI — Taxa de fiscalização sanitária
  (m, 'XXI-01', 'XXI', '1',  21, 'fiscalizacao', 'Fiscalização — academias de ginástica', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 150, null, '{9313,8591}', false),
  (m, 'XXI-04', 'XXI', '4',  21, 'fiscalizacao', 'Fiscalização — clínicas de estética', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 150, null, '{}', false),
  (m, 'XXI-05', 'XXI', '5',  21, 'fiscalizacao', 'Fiscalização — clínicas de vacinação', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 150, null, '{8630506}', false),
  (m, 'XXI-06', 'XXI', '6',  21, 'fiscalizacao', 'Fiscalização — clínicas médicas e policlínicas', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 150, null, '{86305}', false),
  (m, 'XXI-07', 'XXI', '7',  21, 'fiscalizacao', 'Fiscalização — clínicas odontológicas', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 150, null, '{}', false),
  (m, 'XXI-08', 'XXI', '8',  21, 'fiscalizacao', 'Fiscalização — coleta de amostras', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 30, null, '{}', false),
  (m, 'XXI-09', 'XXI', '9',  21, 'fiscalizacao', 'Fiscalização — comércio de aparelhos médico-hospitalares', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 150, null, '{4773,7729203}', false),
  (m, 'XXI-10', 'XXI', '10', 21, 'fiscalizacao', 'Fiscalização — comércio de aparelhos ortopédicos', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 150, null, '{}', false),
  (m, 'XXI-11', 'XXI', '11', 21, 'fiscalizacao', 'Fiscalização — comércio de material odontológico', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 150, null, '{4645103}', false),
  (m, 'XXI-12', 'XXI', '12', 21, 'fiscalizacao', 'Fiscalização — consultórios de fonoaudiologia', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 110, null, '{8650006}', false),
  (m, 'XXI-13', 'XXI', '13', 21, 'fiscalizacao', 'Fiscalização — consultórios de medicina veterinária', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 90, null, '{7500}', false),
  (m, 'XXI-14', 'XXI', '14', 21, 'fiscalizacao', 'Fiscalização — consultórios de psicologia', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 110, null, '{8650003}', false),
  (m, 'XXI-15', 'XXI', '15', 21, 'fiscalizacao', 'Fiscalização — consultórios médicos', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 90, null, '{8630503}', false),
  (m, 'XXI-16', 'XXI', '16', 21, 'fiscalizacao', 'Fiscalização — consultórios odontológicos', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 90, null, '{8630504}', false),
  (m, 'XXI-17', 'XXI', '17', 21, 'fiscalizacao', 'Fiscalização — dispensários de medicamentos', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 150, null, '{}', false),
  (m, 'XXI-18', 'XXI', '18', 21, 'fiscalizacao', 'Fiscalização — distribuidores de alimentos', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 250, null, '{463,4691}', false),
  (m, 'XXI-19', 'XXI', '19', 21, 'fiscalizacao', 'Fiscalização — distribuidores de medicamentos e cosméticos', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 250, null, '{4644,4646}', false),
  (m, 'XXI-20', 'XXI', '20', 21, 'fiscalizacao', 'Fiscalização — estabelecimentos de hidroterápicos e saunas', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 150, null, '{9609205}', false),
  (m, 'XXI-21', 'XXI', '21', 21, 'fiscalizacao', 'Fiscalização — estabelecimentos de prótese dentária', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 90, null, '{3250706}', false),
  (m, 'XXI-22', 'XXI', '22', 21, 'fiscalizacao', 'Fiscalização — farmácias homeopáticas e ervanários', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 150, null, '{4771703}', false),
  (m, 'XXI-23', 'XXI', '23', 21, 'fiscalizacao', 'Fiscalização — gabinetes de massagista', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 90, null, '{}', false),
  (m, 'XXI-24', 'XXI', '24', 21, 'fiscalizacao', 'Fiscalização — gabinetes de podologia', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 90, null, '{8690904}', false),
  (m, 'XXI-25', 'XXI', '25', 22, 'fiscalizacao', 'Fiscalização — indústria, comércio e serviços em geral (por porte)', 'LC nº 367/2014, art. 126, Tabelas XXI e XXII',
     'estabelecimento', 'anual', 'por_porte', true, 70,
     '{"minimo": 70, "pequeno": 100, "medio": 150, "grande": 210, "excepcional": 350}', '{}', true),
  (m, 'XXI-26', 'XXI', '26', 21, 'fiscalizacao', 'Fiscalização — farmácias de manipulação', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 100, null, '{4771702}', false),
  (m, 'XXI-28', 'XXI', '28', 21, 'fiscalizacao', 'Fiscalização — óticas', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 120, null, '{4774,3250709}', false),
  (m, 'XXI-29', 'XXI', '29', 21, 'fiscalizacao', 'Fiscalização — piscinas públicas', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 150, null, '{}', false),
  (m, 'XXI-31', 'XXI', '31', 21, 'fiscalizacao', 'Fiscalização — salões de beleza e estética', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 60, null, '{9602501,9602502}', false),
  (m, 'XXI-32', 'XXI', '32', 21, 'fiscalizacao', 'Fiscalização — transportadoras de pacientes', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 200, null, '{8622,8621602}', false),
  (m, 'XXI-33', 'XXI', '33', 21, 'fiscalizacao', 'Fiscalização — transportadoras de alimentos', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 200, null, '{4930201,4930202}', false),
  (m, 'XXI-34', 'XXI', '34', 21, 'fiscalizacao', 'Fiscalização — transportadoras de medicamentos e cosméticos', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 200, null, '{}', false),
  (m, 'XXI-35', 'XXI', '35', 21, 'fiscalizacao', 'Fiscalização — transportadoras de saneantes', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'anual', 'fixo', true, 200, null, '{}', false),
  -- Tabela XXI — veículos
  (m, 'XXI-36', 'XXI', '36', 25, 'fiscalizacao', 'Fiscalização — veículo de transporte de produtos', 'LC nº 367/2014, art. 126, Tabela XXI', 'veiculo', 'anual', 'fixo', true, 60, null, '{}', false),
  (m, 'XXI-37', 'XXI', '37', 25, 'fiscalizacao', 'Fiscalização — veículo de transporte de pacientes', 'LC nº 367/2014, art. 126, Tabela XXI', 'veiculo', 'anual', 'fixo', true, 60, null, '{}', false),
  -- Tabela XXI — cobradas quando acontecem
  (m, 'XXI-02', 'XXI', '2',  33, 'evento', 'Alteração de endereço', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'por_evento', 'fixo', true, 30, null, '{}', false),
  (m, 'XXI-03', 'XXI', '3',  34, 'evento', 'Alteração de responsável técnico', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'por_evento', 'fixo', true, 30, null, '{}', false),
  (m, 'XXI-27', 'XXI', '27', 35, 'evento', 'Inspeção sanitária a pedido (por porte)', 'LC nº 367/2014, art. 126, Tabelas XXI e XXII',
     'estabelecimento', 'por_evento', 'por_porte', true, 35,
     '{"minimo": 35, "pequeno": 50, "medio": 75, "grande": 105, "excepcional": 150}', '{}', false),
  (m, 'XXI-30', 'XXI', '30', 36, 'evento', 'Registro de regularidade', 'LC nº 367/2014, art. 126, Tabela XXI', 'estabelecimento', 'por_evento', 'fixo', true, 30, null, '{}', false)
  on conflict (municipio_id, codigo) do update set
    tabela = excluded.tabela, item = excluded.item, ordem = excluded.ordem, tipo = excluded.tipo,
    descricao = excluded.descricao, base_legal = excluded.base_legal, aplica_a = excluded.aplica_a,
    cobranca = excluded.cobranca, calculo = excluded.calculo, em_unidade_fiscal = excluded.em_unidade_fiscal,
    valor = excluded.valor, valores_porte = excluded.valores_porte, cnaes = excluded.cnaes,
    padrao = excluded.padrao, ativa = true;
end $$;

commit;

-- Resumo
select m.nome,
       (select count(*) from public.cnae_risco)                                                        as cnaes_cib88,
       count(*) filter (where v.situacao = 'estadual')                                                  as estaduais,
       count(*) filter (where v.situacao in ('em_dia', 'vencendo', 'vencido', 'sem_alvara'))            as municipais_sujeitos,
       count(*) filter (where v.situacao = 'nao_sujeito')                                               as nao_sujeitos,
       (select count(*) from public.taxas t where t.municipio_id = m.id and t.ativa)                    as taxas_ativas,
       public.valor_unidade_fiscal(m.id)                                                                as unidade_fiscal_hoje
  from public.municipios m
  left join public.v_estabelecimentos v on v.municipio_id = m.id
 group by m.id, m.nome
 order by m.nome;
