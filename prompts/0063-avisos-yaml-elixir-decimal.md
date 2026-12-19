---
prompt: 0063
fecha: 2026-12-18T00:00:00-03:00
autor: Agustín Bereciartúa <bereciartua.agustin@gmail.com>
modelo: claude-opus-5-5
issue: 133
---

# 0063 — Avisos de seguridad de `yaml_elixir` y `decimal` (issue #133)

**Contexto:** el PR #132 de Dependabot (`decimal` 3.2.1) tenía en rojo el
job de calidad por un aviso en `yaml_elixir`, que no tocaba.

## Prompt

> revisa pr ew issues algo que revisar mergear o que?

> merge y dale, actualiza el pr y lo mergeo

## Resultado

- `mix.lock`: `yaml_elixir` 2.12.2 → 2.13.1 y `decimal` 3.2.0 → 3.2.1.
- `mix hex.audit` y `mix deps.audit` sin avisos; la suite pasa igual.

## Decisiones tomadas

1. Las dos en un solo PR, que reemplaza al #132: cada una por separado
   deja la auditoría en rojo por el aviso de la otra.
2. El rango de `:decimal` en `mix.exs` no sube: excluir 2.x y 3.0–3.2.0
   rompería la resolución de quien todavía no puede subir.
