-- =============================================================================
-- Identidade de cada prefeitura na tela de entrada ({slug}.DOMINIO_BASE):
-- brasão (municipios.brasao_url) e até 6 fotos da cidade.
-- Formato: [{"url": "https://…", "legenda": "Igreja Matriz", "credito": "Foto: Fulano"}]
-- As imagens ficam no armazenamento público "marcas" ({municipio_id}/…),
-- enviadas por scripts/marca-municipio.mjs.
-- =============================================================================
alter table public.municipios
  add column if not exists fotos_entrada jsonb not null default '[]'::jsonb
  check (jsonb_typeof(fotos_entrada) = 'array' and jsonb_array_length(fotos_entrada) <= 6);

insert into storage.buckets (id, name, public)
values ('marcas', 'marcas', true)
on conflict (id) do nothing;
