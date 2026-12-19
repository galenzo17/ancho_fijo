---
prompt: 0064
fecha: 2026-12-18T00:00:00-03:00
autor: Agustín Bereciartúa <bereciartua.agustin@gmail.com>
modelo: claude-opus-5-5
issue: 135
---

# 0064 — `transliterar: true`: textos en ASCII al escribir (issue #135)

**Contexto:** la issue salió de comparar la librería con un consumidor real
de archivos banco-empresa, que normaliza cada nombre y cada glosa a mano
antes de escribir porque el banco rechaza las tildes.

## Prompt

> luego /loop revisa el repo y dime que le falta a este repo y crea las
> issues arma los pr y de nuevo merge y dale

## Resultado

- `Transcodificacion.transliterar/1`: descomposición NFD sin las marcas y
  una tabla para lo que NFD no separa (`ß`, `æ`, `ø`, comillas y guiones
  tipográficos).
- La opción en `Campo`, solo para `:texto`, aplicada en `formatear/3` antes
  de las reglas y en `canonico/2` para las condiciones cruzadas.
- Serialización, esquema JSON, `documentar/2`, `inspect/1` y los dos README.
- Tests, con una propiedad: el resultado es siempre ASCII e idempotente.

## Decisiones tomadas

1. Un carácter sin equivalente es un error y no un `?` ni un espacio: en el
   nombre de un beneficiario, eso es un dato inventado.
2. No deja una advertencia por campo, a diferencia de `truncar:`: está
   declarado en el layout y en una nómina saldría en la mitad de las filas.
3. No quita puntuación ni pasa a mayúsculas: cada banco admite un juego
   distinto, y `patron:` ya lo verifica después de transliterar.
