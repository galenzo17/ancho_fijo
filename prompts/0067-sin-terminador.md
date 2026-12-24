---
prompt: 0067
fecha: 2026-12-24T13:59:29-03:00
autor: Agustin Bereciartua <bereciartua.agustin@gmail.com>
modelo: claude-opus-5-5
issue: 137
---

# 0067 — `terminador: :ninguno` al leer (issue #137)

**Contexto:** primer punto de la 0.6 del ROADMAP: `escribir/3` escribía
archivos sin terminador que `parsear/3` no podía leer.

## Prompt

> Hola, buenas. Bueno, en este PR actualiza main, o sea, pool de main, y
> revisa las issues, por cada issue un PR, y por cada PR un merge, y después
> así sucesivamente en un /loop

## Resultado

- `Entrada.cortar_registros/2` corta bloques cada `largo` bytes, arrastrando
  el registro partido entre bloques; lo usan `parsear/3` y `stream/3`, con
  `Layout` y `Multiregistro`.
- `detectar/2` con `layout:` sugiere `terminador: :ninguno`.
- Corrección posterior (#150, antes de publicarse): un archivo de menos de
  tres bytes nunca salía de la espera del BOM y se entregaba como un solo
  registro; lo encontró la propiedad de round-trip en CI con dos registros
  de un byte.

## Decisiones tomadas

1. Dentro de un registro no se busca ningún terminador: un COMP-3 puede
   traer 0x0D, y la 0.8 depende de eso.
2. Un BOM va pegado al primer registro (mide `largo + 3`), así `bom:` se
   comporta igual que con terminadores en vez de correr todo tres bytes.
3. Un resto final hecho solo de `\r`/`\n` sale como línea vacía y
   `omitir_vacias` lo descarta; cualquier otro resto es un diagnóstico.
4. UTF-8 con `unidad: :caracteres`, o un `Multiregistro` con largos
   distintos, es `ArgumentError`: cortar por bytes ahí sería adivinar.
