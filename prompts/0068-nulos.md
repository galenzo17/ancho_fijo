---
prompt: 0068
fecha: 2026-12-24T00:00:00-03:00
autor: Agustin Bereciartua <bereciartua.agustin@gmail.com>
modelo: claude-opus-5-5
issue: 138
---

# 0068 — `nulos:`: centinelas que significan "sin valor" (issue #138)

**Contexto:** segundo punto de la 0.6 del ROADMAP, dentro del mismo loop
que #137: `99999999` era un error de fecha y `0001-01-01` se leía como el
año 1 sin avisar.

## Prompt

> Retoma el loop porque ya tengo de nuevo el límite y sigue con lo que
> estábamos haciendo. A full, ultra thin, ultrathink.

## Resultado

- `nulos:` en `Campo`, guardado en `campo.reglas` como `por_defecto:`, así
  que la serialización, el esquema JSON e `inspect/1` lo llevan sin código
  aparte; `documentar/2` lo muestra junto al default.
- Al leer, el texto del campo sin su relleno se compara con cada centinela,
  recortado igual; uno que coincide es `nil`.
- Al escribir, `nil` es el primer centinela, y un valor que se escribiría
  como uno es un diagnóstico.
- Los generadores producen `nil` y filtran los valores que chocan.

## Decisiones tomadas

1. Lo que la issue dejaba abierto: `nil` se escribe como el primer
   centinela, no en blanco. Un archivo que dice "sin valor" con `99999999`
   lo dice igual de vuelta, y el round-trip vale. `:por_defecto` manda si
   está: es una declaración más específica de qué escribir.
2. Un centinela es `nil` aunque el campo no sea `:opcional`; un blanco
   sigue necesitando `:opcional`. Son dos formas distintas de faltar.
3. Escribir un valor cuyo texto es un centinela es un error y no una
   advertencia: `~D[0001-01-01]` se volvería a leer como `nil`, y eso es
   inventar un "sin valor".
4. Un centinela vacío o de puros espacios es un layout inválido: no se
   distinguiría de un campo en blanco.
