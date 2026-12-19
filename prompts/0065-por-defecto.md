---
prompt: 0065
fecha: 2026-12-18T21:21:54-03:00
autor: Agustin Bereciartua <bereciartua.agustin@gmail.com>
modelo: claude-opus-5-5
issue: 136
---

# 0065 — `por_defecto:`: lo que se escribe cuando el registro no trae el campo (issue #136)

**Contexto:** de la misma comparación que #135: los layouts reales tienen
decenas de campos que el emisor casi nunca informa y que el banco exige con
un valor. `:constante` no sirve porque en la respuesta traen otro.

## Prompt

> luego /loop revisa el repo y dime que le falta a este repo y crea las
> issues arma los pr y de nuevo merge y dale

## Resultado

- `por_defecto:` en `Campo`, validado escribiéndolo con el propio campo, así
  que pasa por el tipo, el largo y las reglas.
- `Escritor.con_defaults/2` completa el registro antes de las condiciones
  cruzadas y de elegir la variante; `Multiregistro` la usa antes de
  acumular, para que el trailer sume lo que se escribe.
- Serialización (con las formas de los extremos de `rango:`), esquema JSON,
  `documentar/2`, `inspect/1`, generadores y los dos README.

## Decisiones tomadas

1. Es un valor del tipo del campo (`0`, `~D[2000-01-01]`) y no el texto
   crudo: el relleno y el formato los sigue poniendo el campo.
2. En un campo de control no se usa: si el registro no trae el total, sale
   calculado, y un default ahí parecería un total declarado que no cuadra.
3. Vive en `campo.reglas` y no suelto en `Campo`: con un campo más el struct
   pasaba de 32 claves y la VM dejaba de representarlo como flatmap (lo
   encontró `credo --strict`).
4. Los generadores no producen `nil` en un opcional con default: se
   escribiría el default y el round-trip no valdría.
