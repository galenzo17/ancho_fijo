# Regenera los fixtures: mix run test/fixtures/generar.exs
#
# Existe porque dos de estos archivos no se pueden editar a mano de forma
# confiable: el de latin-1 se corrompe al abrirlo en un editor UTF-8, y el que
# no tiene terminador final lo recupera cualquier editor que "arregle" el
# archivo al guardar.

destino = Path.expand(__DIR__)

# Layout que todos los fixtures de nómina describen, 48 posiciones:
#   rut          1-10   texto
#   beneficiario 11-30  texto
#   monto        31-40  decimal con 2 decimales implícitos
#   fecha        41-48  fecha AAAAMMDD
fila = fn rut, nombre, monto, fecha ->
  String.pad_trailing(rut, 10) <>
    String.pad_trailing(nombre, 20) <>
    String.pad_leading(monto, 10, "0") <>
    fecha
end

lineas = fn filas -> Enum.map_join(filas, "", &(&1 <> "\n")) end

escribir = fn nombre, contenido ->
  ruta = Path.join(destino, nombre)
  File.write!(ruta, contenido)
  IO.puts("#{nombre}: #{byte_size(contenido)} bytes")
end

escribir.(
  "nomina_correcta.txt",
  lineas.([
    fila.("12345678-9", "JUAN PEREZ SOTO", "125000", "20240115"),
    fila.("98765432-1", "ANA MARIA ROJAS", "9990050", "20240115"),
    fila.("11111111-1", "PEDRO GONZALEZ", "45", "20240116")
  ])
)

# Los acentos y la ñ como un solo byte, que es lo que manda un mainframe.
escribir.(
  "nomina_latin1.txt",
  lineas.([
    fila.("12345678-9", "JOSÉ MUÑOZ PEÑA", "125000", "20240115"),
    fila.("98765432-1", "MARÍA ROJAS ÑAÑEZ", "9990050", "20240115")
  ])
  |> then(&:unicode.characters_to_binary(&1, :utf8, :latin1))
)

# A la segunda fila le faltan 2 posiciones de la fecha: el emisor no rellenó un
# campo que venía vacío.
escribir.(
  "nomina_fila_corta.txt",
  lineas.([
    fila.("12345678-9", "JUAN PEREZ SOTO", "125000", "20240115"),
    String.slice(fila.("98765432-1", "ANA MARIA ROJAS", "9990050", "20240115"), 0..45),
    fila.("11111111-1", "PEDRO GONZALEZ", "45", "20240116")
  ])
)

# Layout con la glosa al final, 60 posiciones:
#   rut    1-10   texto
#   fecha  11-18  fecha AAAAMMDD
#   monto  19-30  decimal con 2 decimales implícitos
#   glosa  31-60  texto
#
# El emisor recorta los espacios finales de cada línea, así que las dos
# primeras llegan cortas. La tercera llena la glosa completa y llega entera.
fila_glosa = fn rut, fecha, monto, glosa ->
  String.pad_trailing(rut, 10) <>
    fecha <>
    String.pad_leading(monto, 12, "0") <>
    String.pad_trailing(glosa, 30)
end

escribir.(
  "nomina_glosa_recortada.txt",
  lineas.([
    String.trim_trailing(fila_glosa.("12345678-9", "20240115", "125000", "PAGO NOMINA ENERO")),
    String.trim_trailing(fila_glosa.("98765432-1", "20240115", "9990050", "ANTICIPO")),
    fila_glosa.("11111111-1", "20240116", "45", "REEMBOLSO GASTOS MENORES OK   ")
  ])
)

# El que "es de ancho fijo" y salió de un Excel.
escribir.("nomina_en_realidad_csv.csv", """
rut;beneficiario;monto;fecha
12345678-9;JUAN PEREZ SOTO;1250,00;15-01-2024
98765432-1;ANA MARIA ROJAS;99900,50;15-01-2024
11111111-1;PEDRO GONZALEZ;0,45;16-01-2024
""")

# Sin terminador final y con CRLF, como sale de un servidor Windows.
escribir.(
  "nomina_sin_terminador_final.txt",
  Enum.join(
    [
      fila.("12345678-9", "JUAN PEREZ SOTO", "125000", "20240115"),
      fila.("98765432-1", "ANA MARIA ROJAS", "9990050", "20240115")
    ],
    "\r\n"
  )
)

# Nómina multiregistro estilo banco chileno: header (01), detalles (02) y
# trailer (09) con cantidad y suma de montos. El header mide 40, el detalle
# 50 y el trailer 24: cada tipo tiene su propio largo.
header = fn empresa, fecha, glosa ->
  "01" <> String.pad_trailing(empresa, 10) <> fecha <> String.pad_trailing(glosa, 20)
end

detalle = fn rut, nombre, monto, cuenta ->
  "02" <>
    String.pad_trailing(rut, 10) <>
    String.pad_trailing(nombre, 20) <>
    String.pad_leading(monto, 10, "0") <> String.pad_leading(cuenta, 8, "0")
end

trailer = fn cantidad, total ->
  "09" <> String.pad_leading(cantidad, 6, "0") <> String.pad_leading(total, 16, "0")
end

# Los RUT llevan el dígito verificador correcto: en el multiregistro los
# campos son :rut y se validan al leer.
rut = fn cuerpo -> "#{cuerpo}-#{AnchoFijo.Rut.digito_verificador(cuerpo)}" end

detalles = [
  detalle.(rut.(12_345_678), "JUAN PEREZ SOTO", "125000", "11223344"),
  detalle.(rut.(98_765_432), "ANA MARIA ROJAS", "9990050", "55667788"),
  detalle.(rut.(11_111_111), "PEDRO GONZALEZ", "45", "99001122")
]

escribir.(
  "nomina_multiregistro.txt",
  lineas.(
    [header.(rut.(76_543_210), "20240115", "SUELDOS ENERO") | detalles] ++
      [trailer.("3", "10115095")]
  )
)

# Un archivo NACHA (ACH) de dos lotes PPD, uno de créditos y uno de débitos,
# con una addenda, los totales y el entry hash calculados como manda el
# Apéndice Tres, y el relleno de nueves hasta completar bloques de diez.
# Datos inventados: routing numbers con dígito verificador válido pero que no
# son de ningún banco, cuentas y nombres ficticios.
aba = fn ocho ->
  d = ocho |> String.graphemes() |> Enum.map(&String.to_integer/1)

  suma =
    3 * (Enum.at(d, 0) + Enum.at(d, 3) + Enum.at(d, 6)) +
      7 * (Enum.at(d, 1) + Enum.at(d, 4) + Enum.at(d, 7)) + (Enum.at(d, 2) + Enum.at(d, 5))

  ocho <> Integer.to_string(rem(10 - rem(suma, 10), 10))
end

izq = fn texto, largo -> String.pad_trailing(texto, largo) end
num = fn valor, largo -> String.pad_leading(Integer.to_string(valor), largo, "0") end

origen = "99100001"
destino = "99200002"

cabecera_archivo =
  "1" <>
    "01" <>
    " " <>
    aba.(destino) <>
    " " <>
    aba.(origen) <>
    "240115" <>
    "0930" <>
    "A" <>
    "094" <>
    "10" <>
    "1" <>
    izq.("BANCO DESTINO FICTICIO", 23) <> izq.("EMPRESA ORIGEN FICTICIA", 23) <> izq.("", 8)

cabecera_lote = fn numero, clase ->
  "5" <>
    num.(clase, 3) <>
    izq.("EMPRESA FICTICIA", 16) <>
    izq.("", 20) <>
    "1234567890" <>
    "PPD" <>
    izq.("SUELDOS", 10) <>
    "240115" <> "240116" <> "   " <> "1" <> origen <> num.(numero, 7)
end

entrada = fn codigo, routing, cuenta, centavos, nombre, addenda?, secuencia ->
  "6" <>
    num.(codigo, 2) <>
    aba.(routing) <>
    izq.(cuenta, 17) <>
    num.(centavos, 10) <>
    izq.("ID" <> num.(secuencia, 6), 15) <>
    izq.(nombre, 22) <> "  " <> if(addenda?, do: "1", else: "0") <> origen <> num.(secuencia, 7)
end

addenda = fn texto, secuencia ->
  "7" <> "05" <> izq.(texto, 80) <> "0001" <> num.(secuencia, 7)
end

control_lote = fn numero, clase, entradas, addendas, debito, credito ->
  hash =
    entradas
    |> Enum.map(fn {_c, routing, _cta, _ctv, _n, _a} -> String.to_integer(routing) end)
    |> Enum.sum()
    |> rem(10_000_000_000)

  "8" <>
    num.(clase, 3) <>
    num.(length(entradas) + addendas, 6) <>
    num.(hash, 10) <>
    num.(debito, 12) <>
    num.(credito, 12) <>
    "1234567890" <> izq.("", 19) <> izq.("", 6) <> origen <> num.(numero, 7)
end

lote1 = [
  {22, "99300003", "000123456789", 125_000, "JUAN PEREZ FICTICIO", true},
  {32, "99400004", "987654321", 9_990_050, "ANA ROJAS FICTICIA", false},
  {22, "99500005", "5550001", 45, "PEDRO GONZALEZ FICT", false}
]

lote2 = [
  {27, "99300003", "000123456789", 50_000, "JUAN PEREZ FICTICIO", false},
  {37, "99600006", "11112222", 7_500, "MARIA SOTO FICTICIA", false}
]

lineas_lote1 =
  [cabecera_lote.(1, 220)] ++
    Enum.flat_map(Enum.with_index(lote1, 1), fn {{c, r, cta, ctv, n, a?}, i} ->
      [entrada.(c, r, cta, ctv, n, a?, i)] ++
        if(a?, do: [addenda.("PAGO DE SUELDO ENERO 2024", i)], else: [])
    end) ++
    [control_lote.(1, 220, lote1, 1, 0, Enum.sum(Enum.map(lote1, &elem(&1, 3))))]

lineas_lote2 =
  [cabecera_lote.(2, 225)] ++
    Enum.map(Enum.with_index(lote2, 4), fn {{c, r, cta, ctv, n, a?}, i} ->
      entrada.(c, r, cta, ctv, n, a?, i)
    end) ++
    [control_lote.(2, 225, lote2, 0, Enum.sum(Enum.map(lote2, &elem(&1, 3))), 0)]

hash_archivo =
  [lote1, lote2]
  |> Enum.map(fn l ->
    l
    |> Enum.map(fn {_c, r, _, _, _, _} -> String.to_integer(r) end)
    |> Enum.sum()
    |> rem(10_000_000_000)
  end)
  |> Enum.sum()
  |> rem(10_000_000_000)

cuerpo = [cabecera_archivo] ++ lineas_lote1 ++ lineas_lote2
sin_relleno = length(cuerpo) + 1
bloques = div(sin_relleno + 9, 10)

control_archivo =
  "9" <>
    num.(2, 6) <>
    num.(bloques, 6) <>
    num.(length(lote1) + 1 + length(lote2), 8) <>
    num.(hash_archivo, 10) <>
    num.(Enum.sum(Enum.map(lote2, &elem(&1, 3))), 12) <>
    num.(Enum.sum(Enum.map(lote1, &elem(&1, 3))), 12) <> izq.("", 39)

relleno = List.duplicate(String.duplicate("9", 94), bloques * 10 - sin_relleno)

escribir.("nacha_ppd.txt", lineas.(cuerpo ++ [control_archivo] ++ relleno))

# Un archivo CNAB 240 de FEBRABAN, servicio de pagos, con CRLF como sale de
# los sistemas bancarios de Windows: un lote de crédito en cuenta (dos pagos,
# cada segmento A con su B) y un lote de TED con un pago sin segmento B, que
# el manual marca obligatorio pero hay bancos que no lo piden. La empresa
# tiene el CNPJ alfanumérico del ejemplo de la Receita Federal
# (12.ABC.345/01DE-35, dígitos verificadores válidos); los favorecidos, CPF
# de prueba con dígito válido. Bancos, agencias, cuentas y nombres ficticios.
alfa = fn texto, largo -> String.pad_trailing(texto, largo) end
banco = "999"
cnpj = "12ABC34501DE35"

empresa =
  "2" <>
    cnpj <>
    alfa.("CONVENIO FICT 001", 20) <>
    num.(1234, 5) <> "5" <> num.(678_901, 12) <> "2" <> " " <> alfa.("EMPRESA FICTICIA LTDA", 30)

header_de_arquivo =
  banco <>
    "0000" <>
    "0" <>
    alfa.("", 9) <>
    empresa <>
    alfa.("BANCO FICTICIO SA", 30) <>
    alfa.("", 10) <>
    "1" <>
    "15012024" <>
    "093015" <>
    num.(42, 6) <> "103" <> "00000" <> alfa.("", 20) <> alfa.("", 20) <> alfa.("", 29)

header_de_lote = fn lote, servico, forma ->
  banco <>
    num.(lote, 4) <>
    "1" <>
    "C" <>
    servico <>
    forma <>
    "046" <>
    " " <>
    empresa <>
    alfa.("", 40) <>
    alfa.("RUA FICTICIA", 30) <>
    num.(100, 5) <>
    alfa.("SALA 1", 15) <>
    alfa.("SAO PAULO", 20) <>
    "01310" <> "100" <> "SP" <> "01" <> alfa.("", 6) <> alfa.("", 10)
end

segmento_a = fn lote, sequencia, camara, {banco_fav, agencia, conta, nome}, seu_numero, centavos ->
  banco <>
    num.(lote, 4) <>
    "3" <>
    num.(sequencia, 5) <>
    "A" <>
    "0" <>
    "00" <>
    camara <>
    banco_fav <>
    num.(agencia, 5) <>
    "0" <>
    num.(conta, 12) <>
    "1" <>
    " " <>
    alfa.(nome, 30) <>
    alfa.(seu_numero, 20) <>
    "16012024" <>
    "BRL" <>
    num.(0, 15) <>
    num.(centavos, 15) <>
    alfa.("", 20) <>
    "00000000" <>
    num.(0, 15) <>
    alfa.("", 40) <>
    alfa.("", 2) <> alfa.("", 5) <> alfa.("", 2) <> alfa.("", 3) <> "0" <> alfa.("", 10)
end

segmento_b = fn lote, sequencia, cpf, endereco ->
  banco <>
    num.(lote, 4) <>
    "3" <>
    num.(sequencia, 5) <>
    "B" <>
    alfa.("", 3) <>
    "1" <>
    String.pad_leading(cpf, 14, "0") <>
    alfa.(endereco, 35) <> alfa.("", 60) <> alfa.("", 99) <> "000000" <> "00000000"
end

trailer_de_lote = fn lote, registros, centavos ->
  banco <>
    num.(lote, 4) <>
    "5" <>
    alfa.("", 9) <>
    num.(registros, 6) <>
    num.(centavos, 18) <> num.(0, 18) <> num.(0, 6) <> alfa.("", 165) <> alfa.("", 10)
end

ana = {"998", 101, 123_456, "ANA SOUZA FICTICIA"}
joao = {"997", 2020, 98_765_432, "JOAO SILVA FICTICIO"}
maria = {"996", 33, 5_550_001, "MARIA COSTA FICTICIA"}

lote_credito = [
  header_de_lote.(1, "20", "01"),
  segmento_a.(1, 1, "000", ana, "PAG-0001", 150_000),
  segmento_b.(1, 2, "12345678909", "RUA DAS FLORES 10"),
  segmento_a.(1, 3, "000", joao, "PAG-0002", 2_345_678),
  segmento_b.(1, 4, "11144477735", "AV CENTRAL 2000"),
  trailer_de_lote.(1, 6, 150_000 + 2_345_678)
]

lote_ted = [
  header_de_lote.(2, "20", "41"),
  segmento_a.(2, 1, "018", maria, "PAG-0003", 99),
  trailer_de_lote.(2, 3, 99)
]

trailer_de_arquivo =
  banco <>
    "9999" <> "9" <> alfa.("", 9) <> num.(2, 6) <> num.(11, 6) <> num.(0, 6) <> alfa.("", 205)

cnab = [header_de_arquivo] ++ lote_credito ++ lote_ted ++ [trailer_de_arquivo]
Enum.each(cnab, &(byte_size(&1) == 240 or raise("un registro CNAB 240 mide #{byte_size(&1)}")))
escribir.("cnab240_pagamentos.txt", Enum.map_join(cnab, "", &(&1 <> "\r\n")))

# Un archivo de mainframe tal como sale, RECFM=F con LRECL=55 y sin
# terminadores, en EBCDIC IBM 037. Cada registro es este copybook:
#
#   05 CUENTA   PIC X(10).
#   05 TITULAR  PIC X(20).
#   05 FECHA    PIC 9(8).                AAAAMMDD
#   05 IMPORTE  PIC S9(9)V99 COMP-3.     6 bytes
#   05 CUOTAS   PIC S9(3).               signo sobreimpreso
#   05 SALDO    PIC S9(5)V99 COMP-3.     4 bytes; en blancos si no hay
#   05 FILLER   PIC X(4).
#
# Los bytes se arman acá a mano, sin la librería: la tabla de abajo es la
# de IBM 037 para lo que estos registros usan, y el empaquetado y el
# sobreimpreso se calculan aparte. Así el fixture contrasta la
# implementación en vez de repetirla.
ebcdic = fn texto ->
  for <<c::utf8 <- texto>>, into: <<>> do
    case c do
      ?\s -> <<0x40>>
      c when c in ?0..?9 -> <<0xF0 + c - ?0>>
      c when c in ?A..?I -> <<0xC1 + c - ?A>>
      c when c in ?J..?R -> <<0xD1 + c - ?J>>
      c when c in ?S..?Z -> <<0xE2 + c - ?S>>
      ?É -> <<0x71>>
      ?Í -> <<0x75>>
      ?Ñ -> <<0x69>>
      ?Ó -> <<0xEE>>
    end
  end
end

x = fn texto, largo -> ebcdic.(String.pad_trailing(texto, largo)) end

comp3 = fn
  nil, bytes ->
    :binary.copy(<<0x40>>, bytes)

  valor, bytes ->
    digitos = valor |> abs() |> Integer.to_string() |> String.pad_leading(2 * bytes - 1, "0")
    medios = for(<<d <- digitos>>, do: d - ?0) ++ [if(valor < 0, do: 0xD, else: 0xC)]
    for [alto, bajo] <- Enum.chunk_every(medios, 2), into: <<>>, do: <<alto::4, bajo::4>>
end

zoned = fn valor, largo ->
  digitos = valor |> abs() |> Integer.to_string() |> String.pad_leading(largo, "0")
  {cuerpo, <<ultimo>>} = String.split_at(digitos, -1)
  ebcdic.(cuerpo) <> <<if(valor < 0, do: 0xD0, else: 0xC0) + ultimo - ?0>>
end

movimiento = fn cuenta, titular, fecha, importe, cuotas, saldo ->
  ebcdic.(cuenta) <>
    x.(titular, 20) <>
    ebcdic.(fecha) <>
    comp3.(importe, 6) <> zoned.(cuotas, 3) <> comp3.(saldo, 4) <> x.("", 4)
end

mainframe = [
  movimiento.("0001234567", "JOSÉ PEÑA", "20240115", 123_456_789, 12, -5_000_000),
  movimiento.("0009876543", "MARÍA LÓPEZ", "20240116", -9_999, -3, nil),
  movimiento.("0005550001", "ANA SOUZA", "20240131", 0, 0, 1)
]

Enum.each(
  mainframe,
  &(byte_size(&1) == 55 or raise("un registro de mainframe mide #{byte_size(&1)}"))
)

escribir.("mainframe_cp037.dat", IO.iodata_to_binary(mainframe))
