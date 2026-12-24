---
prompt: 0072
fecha: 2026-12-24T16:00:00-03:00
autor: Agustin Bereciartua <bereciartua.agustin@gmail.com>
modelo: claude-opus-5-5
issue: 144
---

# 0072 — Mainframe de verdad: EBCDIC, COMP-3 y signo sobreimpreso (issue #144)

**Contexto:** tercera issue de la 0.7 del ROADMAP, en el mismo loop de
issues. `detectar/2` reconocía EBCDIC, pero solo para aconsejar `iconv`, y
un `iconv` destruye los campos empaquetados. La issue pedía las tres piezas
juntas: el code page, el tipo empaquetado y el signo sobreimpreso.

## Prompt

> Retoma el loop porque ya tengo de nuevo el límite y sigue con lo que
> estábamos haciendo. A full, ultra thin, ultrathink.

## Resultado

- `encoding: :cp037`, `:cp1047` y `:cp500` en `Transcodificacion`, en el
  layout y por campo.
- `AnchoFijo.Tipo.Empaquetado` como tipo interno `:empaquetado`, con
  `:precision` y `:sin_signo`.
- `signo: :sobreimpreso` en `Tipo.Signo`, para `:entero` y `:decimal`.
- `test/fixtures/mainframe_cp037.dat`, un archivo `RECFM=F` armado a mano
  en `generar.exs`, sin usar la librería, que se lee y se vuelve a
  escribir byte por byte.

## Decisiones tomadas

1. Las tablas salen de los `.ucm` de ICU (ibm-37, ibm-1047, ibm-500), que
   coinciden con los codecs de Python en los 256 bytes. Las tres son
   permutaciones de U+0000–U+00FF. En el código va la de 037 completa, y
   1047 y 500 como diferencias contra ella: seis y siete bytes.
2. Los controles se rechazan igual que en latin-1, y en EBCDIC la causa
   probable nombra lo más frecuente: un campo que es empaquetado y se
   declaró texto.
3. `:empaquetado` es un tipo interno y no un `:decimal` con otra opción:
   lee bytes y no texto, y no tiene `:separador`, `:moneda` ni `:nulos`.
   Con `unidad: :caracteres` es un layout inválido, porque un empaquetado
   no tiene caracteres.
4. Un empaquetado en blancos (0x40 o 0x20) o en low-values (0x00) es
   vacío, como un campo de texto en blanco: un `COMP-3` sin inicializar
   llega así.
5. Al escribir, el signo es C o D, lo que genera un compilador COBOL; al
   leer se aceptan A–F. `sin_signo: true` escribe F, la forma de un
   `PIC 9(n) COMP-3`.
6. El sobreimpreso usa las letras ASCII de la zona (`{`, `A`–`I`, `}`,
   `J`–`R`), que es como llega a un archivo ASCII y como se transcodifica
   desde EBCDIC (`C0`–`C9`, `D0`–`D9`). Así funciona igual en los dos.
7. El espacio con que se rellenan los huecos y el final del registro es el
   del encoding: 0x40 en EBCDIC. La optimización de línea ASCII del parser
   no se aplica en EBCDIC, donde 0x40 se leería como `@`.
8. El discriminador de un multiregistro compara bytes: los `:valor` se
   guardan también codificados (`crudos`), sin tocar los que se escriben,
   que si no se codificarían dos veces.
9. `assert_round_trip/3` con `terminador: :ninguno` no le pasaba la opción
   a la lectura: un empaquetado negativo terminado en 0 (0x0D) perdía su
   último byte. Se corrigió en el helper.
10. El importador de copybooks COBOL queda para la issue #145, que depende
    de esta.
