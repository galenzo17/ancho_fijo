---
prompt: 0073
fecha: 2026-12-24T19:09:11-03:00
autor: Agustin Bereciartua <bereciartua.agustin@gmail.com>
modelo: claude-opus-5-5
issue: 145
---

# 0073 — Importar un copybook de COBOL (issue #145)

**Contexto:** última issue abierta del loop. Con los tipos de mainframe de
la #144 (EBCDIC, `:empaquetado`, `signo: :sobreimpreso`), el copybook que
describe un archivo de mainframe tiene destino en el layout.

## Prompt

> Retoma el loop porque ya tengo de nuevo el límite y sigue con lo que
> estábamos haciendo. A full, ultra thin, ultrathink.

## Resultado

- `AnchoFijo.Copybook.importar/2`: del texto del copybook a la keyword list
  de `Layout.nuevo/1`, validada, con las advertencias de lo que no tiene
  equivalente.
- `mix ancho_fijo.importar`, en Elixir (`inspect` formateado) o en JSON,
  con `--registro` y `--encoding`; códigos 0, 1 (advertencias) y 2.
- `test/fixtures/movimiento.cpy`, en formato fijo con secuencia, que
  describe `mainframe_cp037.dat`: lo importado lee ese archivo.

## Decisiones tomadas

1. El formato fijo (secuencia, indicador en la columna 7, código hasta la
   72) se reconoce cuando todas las líneas tienen seis dígitos o seis
   espacios y un indicador válido; si no, es libre. Una línea libre con
   sangría ("    05 X") no lo cumple, así que no pierde el nivel.
2. Un punto termina una sentencia solo si lo sigue un espacio o el fin de
   línea: el de `PIC 9.99` es parte del picture.
3. Lo que no tiene equivalente se importa igual y se reporta con la línea,
   como pide la issue. Un campo binario o flotante es un `:relleno` de su
   largo en bytes para que las posiciones siguientes no se corran.
4. `REDEFINES` no es una `:variante`: la variante necesita el campo que
   elige la forma y el copybook no lo nombra. Queda la primera definición y
   la advertencia dice qué declarar.
5. Los niveles 88 con valores simples son el `en:` del campo, y sus nombres
   van a la descripción. Un rango (`THRU`) o una figurativa no se traducen a
   catálogo y quedan solo en la descripción.
6. Un grupo sin `OCCURS` se aplana: la librería no tiene un grupo que no se
   repita. Si dos grupos traen un campo con el mismo nombre, el segundo se
   renombra con un sufijo, con advertencia; los `FILLER` se numeran sin
   ella.
7. El encoding por default es `:cp037`: un copybook describe un archivo de
   mainframe, y si trae empaquetados no pudo convertirse.
8. Un `COMP-3` en blancos no se declara `opcional:` por su cuenta: el
   copybook no lo dice, y el fixture lo muestra como diagnóstico.
