# Roadmap

Hacia dónde va `ancho_fijo`, en qué orden y por qué. Cada punto enlaza a su
issue, que tiene el problema y la propuesta. El orden es una intención; las
fechas no se prometen. Última revisión: 2026-12-18.

## La apuesta

Cortar una línea por posiciones lo hace cualquiera. Lo difícil es enterarse a
tiempo de que el archivo no es el que dice el anexo, y que el error lo diga.
Todo lo que entra al roadmap tiene que servir a una de estas tres cosas:

1. **Ida y vuelta con un banco sin código pegado alrededor.** Si cada
   consumidor escribe el mismo arreglo antes de llamar a la librería, ese
   arreglo es parte del formato y va en el layout.
2. **Diagnósticos que se pueden reenviar.** Línea, campo, qué se esperaba,
   causa probable, y ningún dato personal en el log.
3. **Formatos reales incluidos y probados**, no solo las piezas para armarlos.

## Dónde estamos

| Versión | Qué trajo |
| --- | --- |
| 0.1 – 0.3 | Detectar, leer, escribir, multiregistro, NACHA, trazabilidad, redacción de datos sensibles |
| 0.4 | `OCCURS` y `REDEFINES`, reglas por campo, layouts como JSON, generadores de prueba, guía en inglés |
| **0.5** (lista para publicar) | Windows-1252, BOM/UTF-16/EBCDIC detectados, Cuaderno 43, `mix ancho_fijo.validar`, `transliterar:`, `por_defecto:`, rendimiento |

## 0.6 — El banco responde

Lo que todavía obliga a escribir código alrededor de un archivo de respuesta.

- **Archivos sin terminador de línea** ([#137](https://github.com/galenzo17/ancho_fijo/issues/137)).
  Hoy la librería los escribe y no los puede leer. Es también la base de 0.8.
- **Centinelas de "sin valor"** ([#138](https://github.com/galenzo17/ancho_fijo/issues/138)).
  `99999999` y `0001-01-01` no son fechas.
- **OTP 29 en la matriz** ([#140](https://github.com/galenzo17/ancho_fijo/issues/140)).
  Elixir 1.20 ya lo soporta.

*Está lista cuando* un archivo de respuesta con esos tres rasgos se lee sin
preprocesarlo, y lo que `escribir/3` produce siempre lo lee `parsear/3`.

## 0.7 — Formatos que la gente busca

- **CNAB 240 de FEBRABAN** ([#139](https://github.com/galenzo17/ancho_fijo/issues/139)),
  con el CNPJ como texto: el alfanumérico ya aparece en los layouts de 2026.
- **Nacha 2026** ([#143](https://github.com/galenzo17/ancho_fijo/issues/143)):
  advertir cuando falta `PAYROLL` o `PURCHASE`, exigidos desde el
  [20 de marzo de 2026](https://www.nacha.org/rules/risk-management-topics-company-entry-descriptions).

*Está lista cuando* cada formato tiene la versión de la norma citada, un
archivo de muestra en los tests y su `validar/1`.

## 0.8 — Mainframe de verdad

- **EBCDIC, COMP-3 y signo sobreimpreso** ([#144](https://github.com/galenzo17/ancho_fijo/issues/144)).
  Hoy EBCDIC se detecta, pero el consejo es pasar por `iconv`, que destruye
  un campo empaquetado.
- **Importar un copybook de COBOL** ([#145](https://github.com/galenzo17/ancho_fijo/issues/145)):
  el anexo técnico ya existe, en un `.cpy`.

*Está lista cuando* un archivo `RECFM=F` con COMP-3 se lee desde su copybook
sin ninguna conversión previa.

## 1.0 — Poder depender de esto

No agrega funciones: promete que las que hay no se mueven.

- La API pública y la versión 1 del esquema JSON, congeladas.
- Ninguna ruptura de compatibilidad durante una serie menor completa.
- Un segundo dueño del paquete en Hex; hoy hay uno solo.
- Al menos un proyecto fuera de este repositorio usándola en producción.

## Lo que no vamos a hacer

- **Archivos delimitados.** `detectar/2` avisa que es un CSV; para leerlo
  está [NimbleCSV](https://hex.pm/packages/nimble_csv).
- **ISO 20022 (pain, camt).** Es XML, otro problema. Los formatos de ancho
  fijo van a convivir con él, y traducir entre los dos es de cada proyecto.
- **SFTP, PGP, colas, reintentos.** La librería recibe bytes y entrega
  registros; el transporte es de quien la usa.
- **Adivinar.** Un carácter sin equivalente, un monto que no cabe o una
  fecha ambigua son diagnósticos, nunca un valor inventado.

## Alternativas

Para elegir con información: [posexional](https://hex.pm/packages/posexional)
(MIT) es la más usada en Elixir para archivos posicionales, y
[delimit](https://hex.pm/packages/delimit) (LGPL-3.0) cubre delimitados y
ancho fijo con structs. `ancho_fijo` tiene sentido cuando el problema es
desconfiar del archivo: detección previa, diagnósticos y formatos bancarios.

## Cómo influir

Un archivo real que la librería no lee vale más que un voto: abra un
[issue](https://github.com/galenzo17/ancho_fijo/issues) con el layout y una
línea sin datos personales. Para mandar código,
[CONTRIBUTING.md](CONTRIBUTING.md).
