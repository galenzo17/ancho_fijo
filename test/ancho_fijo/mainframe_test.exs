defmodule AnchoFijo.MainframeTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import AnchoFijo.Fixtures, only: [ruta: 1, leer: 1]
  import AnchoFijo.Test

  alias AnchoFijo.Campo
  alias AnchoFijo.Detector
  alias AnchoFijo.Diagnostico
  alias AnchoFijo.Layout
  alias AnchoFijo.Multiregistro
  alias AnchoFijo.Test.Generadores
  alias AnchoFijo.Tipo.Empaquetado
  alias AnchoFijo.Transcodificacion

  # El copybook del fixture (ver test/fixtures/generar.exs), registro de 55.
  @copybook [
    nombre: "movimientos de mainframe",
    encoding: :cp037,
    campos: [
      [nombre: :cuenta, largo: 10],
      [nombre: :titular, largo: 20],
      [nombre: :fecha, largo: 8, tipo: :fecha, formato: :aaaammdd],
      [nombre: :importe, largo: 6, tipo: :empaquetado, precision: 2],
      [nombre: :cuotas, largo: 3, tipo: :entero, signo: :sobreimpreso],
      [nombre: :saldo, largo: 4, tipo: :empaquetado, precision: 2, opcional: true],
      [nombre: :filler, largo: 4, tipo: :relleno]
    ]
  ]

  defp campo(opciones), do: Campo.nuevo!([nombre: :c, posicion: 1] ++ opciones)

  describe "EBCDIC" do
    test "las letras, los dígitos, los acentos y la ñ están en el mismo lugar en los tres" do
      texto = "JOSÉ PEÑA 0123456789 áéíóú ÁÉÍÓÚ ü"

      for encoding <- [:cp037, :cp1047, :cp500] do
        assert {:ok, bytes} = Transcodificacion.de_utf8(texto, encoding)
        assert byte_size(bytes) == String.length(texto)
        assert Transcodificacion.a_utf8(bytes, encoding) == {:ok, texto}
        assert binary_part(bytes, 0, 4) == <<0xD1, 0xD6, 0xE2, 0x71>>
      end
    end

    test "difieren en los corchetes y los signos, como dicen las tablas de IBM" do
      assert Transcodificacion.de_utf8("[]!^|", :cp037) == {:ok, <<0xBA, 0xBB, 0x5A, 0xB0, 0x4F>>}
      assert Transcodificacion.de_utf8("[]!^|", :cp1047) == {:ok, <<0xAD, 0xBD, 0x5A, 0x5F, 0x4F>>}
      assert Transcodificacion.de_utf8("[]!^|", :cp500) == {:ok, <<0x4A, 0x5A, 0x4F, 0x5F, 0xBB>>}
    end

    property "cada carácter de latin-1 que no es control hace ida y vuelta en los tres" do
      imprimibles = Enum.concat([0x20..0x7E, 0xA0..0xFF])

      check all(
              codepoints <- list_of(member_of(imprimibles), max_length: 40),
              encoding <- member_of([:cp037, :cp1047, :cp500])
            ) do
        texto = List.to_string(codepoints)
        assert {:ok, bytes} = Transcodificacion.de_utf8(texto, encoding)
        assert Transcodificacion.a_utf8(bytes, encoding) == {:ok, texto}
      end
    end

    test "un control es un diagnóstico que sugiere :empaquetado, y un carácter sin byte también" do
      assert {:error, detalle} = Transcodificacion.a_utf8(<<0xC1, 0x12, 0x3C>>, :cp037)
      assert {detalle.motivo, detalle.posicion, detalle.byte} == {:caracter_de_control, 1, 0x12}
      assert Transcodificacion.causa_probable(detalle, :cp037) =~ "declare tipo: :empaquetado"

      assert Transcodificacion.de_utf8("a → b", :cp1047) ==
               {:error, %{posicion: 3, caracter: "→"}}
    end

    test "una línea que parece ASCII imprimible se decodifica igual en EBCDIC" do
      # 0x40 es `@` en ASCII y el espacio en EBCDIC; 0x4B es `K` y el punto.
      layout = Layout.nuevo!(encoding: :cp037, campos: [[nombre: :a, largo: 4, trim: false]])
      assert {:ok, [%{a: "  . "}], []} = AnchoFijo.parsear(layout, "@@K@")
    end

    test "un campo EBCDIC en un layout UTF-8, y unidad: :caracteres" do
      mixto =
        Layout.nuevo!(campos: [[nombre: :a, largo: 3], [nombre: :b, largo: 3, encoding: :cp500]])

      assert {:ok, [%{a: "abc", b: "ABC"}], []} =
               AnchoFijo.parsear(mixto, "abc" <> <<0xC1, 0xC2, 0xC3>>)

      caracteres =
        Layout.nuevo!(encoding: :cp037, unidad: :caracteres, campos: [[nombre: :a, largo: 4]])

      assert {:ok, [%{a: "AÑO"}], []} = AnchoFijo.parsear(caracteres, <<0xC1, 0x69, 0xD6, 0x40>>)
    end

    test "los huecos entre campos y el relleno final se escriben con el espacio EBCDIC" do
      layout =
        Layout.nuevo!(
          encoding: :cp037,
          largo: 10,
          campos: [
            [nombre: :a, largo: 2, tipo: :entero],
            [nombre: :b, posicion: 5, largo: 2],
            [
              nombre: :g,
              posicion: 7,
              tipo: :grupo,
              repetir: 1,
              campos: [[nombre: :c, largo: 1], [nombre: :d, posicion: 3, largo: 1]]
            ]
          ]
        )

      registro = %{a: 7, b: "X", g: [%{c: "Y", d: "Z"}]}

      assert {:ok, linea, []} = AnchoFijo.escribir(layout, [registro], terminador: :ninguno)

      assert linea ==
               <<0xF0, 0xF7, 0x40, 0x40, 0xE7, 0x40, 0xE8, 0x40, 0xE9, 0x40>>

      assert {:ok, [^registro], []} = AnchoFijo.parsear(layout, linea, terminador: :ninguno)
    end

    test "el archivo EBCDIC con terminador 0x25 se lee declarando el terminador como relleno" do
      layout =
        Layout.nuevo!(
          encoding: :cp037,
          campos: [
            [nombre: :rut, largo: 10],
            [nombre: :beneficiario, largo: 20],
            [nombre: :monto, largo: 10, tipo: :decimal, precision: 2],
            [nombre: :fecha, largo: 8, tipo: :fecha, formato: :aaaammdd],
            [nombre: :fin_de_linea, largo: 1, tipo: :relleno]
          ]
        )

      assert {:ok, [primero, segundo], []} =
               AnchoFijo.parsear(layout, ruta("nomina_ebcdic.txt"), terminador: :ninguno)

      assert primero == %{
               rut: "12345678-5",
               beneficiario: "JUAN PEREZ",
               monto: {125_000, 2},
               fecha: ~D[2024-01-15]
             }

      assert segundo.beneficiario == "ANA SOTO"
    end

    test "detectar/2 lo reconoce y contrasta el encoding del layout" do
      {:ok, reporte} = Detector.detectar(ruta("mainframe_cp037.dat"))
      assert reporte.encoding_probable == :ebcdic
      assert Enum.any?(reporte.observaciones, &(&1 =~ "encoding: :cp037"))

      assert [%Diagnostico{tipo: :entrada} = d] =
               Detector.contrastar(
                 reporte,
                 Layout.nuevo!(Keyword.put(@copybook, :encoding, :latin1))
               )
               |> Enum.filter(&(&1.recibido =~ "EBCDIC"))

      assert d.causa_probable =~ "declare encoding: :cp037"

      refute Enum.any?(
               Detector.contrastar(reporte, Layout.nuevo!(@copybook)),
               &(&1.recibido =~ "EBCDIC")
             )
    end
  end

  describe "el fixture RECFM=F, tal como sale del mainframe" do
    test "se lee sin convertirlo, desde la ruta y en stream" do
      layout = Layout.nuevo!(@copybook)

      assert {:ok, [jose, maria, ana], []} =
               AnchoFijo.parsear(layout, ruta("mainframe_cp037.dat"), terminador: :ninguno)

      assert jose == %{
               cuenta: "0001234567",
               titular: "JOSÉ PEÑA",
               fecha: ~D[2024-01-15],
               importe: {123_456_789, 2},
               cuotas: 12,
               saldo: {-5_000_000, 2}
             }

      assert %{titular: "MARÍA LÓPEZ", importe: {-9_999, 2}, cuotas: -3, saldo: nil} = maria
      assert %{importe: {0, 2}, cuotas: 0, saldo: {1, 2}} = ana

      assert [{:ok, ^jose, []}, {:ok, ^maria, []}, {:ok, ^ana, []}] =
               layout
               |> AnchoFijo.stream(ruta("mainframe_cp037.dat"), terminador: :ninguno)
               |> Enum.to_list()
    end

    test "y se escribe igual, byte por byte" do
      contenido = leer("mainframe_cp037.dat")
      layout = Layout.nuevo!(@copybook)
      {:ok, registros, []} = AnchoFijo.parsear(layout, contenido, terminador: :ninguno)
      assert AnchoFijo.escribir(layout, registros, terminador: :ninguno) == {:ok, contenido, []}
    end

    test "leído como latin-1 no pasa la fecha, y la causa apunta a EBCDIC" do
      latin1 = @copybook |> Keyword.put(:encoding, :latin1) |> Layout.nuevo!()

      assert {:ok, [], diagnosticos} =
               AnchoFijo.parsear(latin1, ruta("mainframe_cp037.dat"),
                 terminador: :ninguno,
                 modo: :tolerante
               )

      assert Enum.any?(diagnosticos, &(&1.campo == :fecha))
    end
  end

  describe ":empaquetado" do
    test "los signos C, A, E y F son positivos; D y B, negativos" do
      c = campo(largo: 2, tipo: :empaquetado)

      for {signo, esperado} <- [
            {0xC, 123},
            {0xA, 123},
            {0xE, 123},
            {0xF, 123},
            {0xD, -123},
            {0xB, -123}
          ] do
        assert Campo.extraer(c, <<0x12, 0x3::4, signo::4>>) == {:ok, esperado}
      end
    end

    test "con precisión es {unidades, precision}; sin ella, un entero" do
      assert Campo.extraer(campo(largo: 3, tipo: :empaquetado, precision: 2), <<0x12, 0x34, 0x5D>>) ==
               {:ok, {-12_345, 2}}

      assert Campo.extraer(campo(largo: 1, tipo: :empaquetado), <<0x9C>>) == {:ok, 9}
    end

    test "en blancos o low-values es vacío: nil si es opcional, un diagnóstico si no" do
      opcional = campo(largo: 3, tipo: :empaquetado, opcional: true)

      for blanco <- [<<0x40, 0x40, 0x40>>, <<0x20, 0x20, 0x20>>, <<0, 0, 0>>] do
        assert Campo.extraer(opcional, blanco) == {:ok, nil}

        assert {:error, %Diagnostico{recibido: "un campo en blanco"}} =
                 Campo.extraer(campo(largo: 3, tipo: :empaquetado), blanco)
      end
    end

    test "un medio byte que no es dígito, o un signo que no es signo, dicen dónde y en hexadecimal" do
      c = campo(largo: 3, tipo: :empaquetado)

      assert {:error, d} = Campo.extraer(c, <<0x12, 0xA4, 0x5C>>, linea: 7)
      assert d.recibido == "12 A4 5C"
      assert d.causa_probable =~ "el medio byte 3 es 0xA"
      assert d.esperado == "5 dígitos empaquetados (COMP-3) y el signo"

      assert {:error, d} = Campo.extraer(c, <<0x12, 0x34, 0x56>>)
      assert d.causa_probable =~ "el último medio byte es 0x6, que no es un signo"
    end

    test "al escribir: C y D, F sin signo, y lo que no cabe o no corresponde es un diagnóstico" do
      c = campo(largo: 3, tipo: :empaquetado, precision: 2)
      assert Campo.formatear(c, {12_345, 2}, %{}) == {:ok, <<0x12, 0x34, 0x5C>>, []}
      assert Campo.formatear(c, {-1, 2}, %{}) == {:ok, <<0x00, 0x00, 0x1D>>, []}
      assert Campo.formatear(c, Decimal.new("-1.5"), %{}) == {:ok, <<0x00, 0x15, 0x0D>>, []}
      # Un entero son unidades enteras, como en un :decimal: 12 es 12,00.
      assert Campo.formatear(c, 12, %{}) == {:ok, <<0x01, 0x20, 0x0C>>, []}

      sin_signo = campo(largo: 2, tipo: :empaquetado, sin_signo: true)
      assert Campo.formatear(sin_signo, 7, %{}) == {:ok, <<0x00, 0x7F>>, []}
      assert {:error, d} = Campo.formatear(sin_signo, -7, %{})
      assert d.causa_probable =~ "sin signo"

      assert {:error, d} = Campo.formatear(c, {123_456, 2}, %{})
      assert d.causa_probable == "el valor tiene 6 dígitos y en 3 bytes empaquetados caben 5"

      assert {:error, d} = Campo.formatear(c, {1, 3}, %{})
      assert d.causa_probable =~ "la precisión del valor (3) no es la del campo (2)"

      assert {:error, d} = Campo.formatear(campo(largo: 2, tipo: :empaquetado), {1, 2}, %{})
      assert d.causa_probable =~ "sin :precision se escribe desde un entero"
    end

    test "nil en un opcional se escribe en blancos del encoding" do
      c = campo(largo: 2, tipo: :empaquetado, opcional: true)
      assert Campo.formatear(c, nil, %{encoding: :cp037}) == {:ok, <<0x40, 0x40>>, []}
      assert Campo.formatear(c, nil, %{}) == {:ok, "  ", []}
    end

    test "las reglas miran el valor leído" do
      layout =
        Layout.nuevo!(
          campos: [
            [nombre: :n, largo: 2, tipo: :empaquetado, precision: 2, rango: {{0, 2}, {500, 2}}]
          ]
        )

      assert {:ok, [%{n: {-1, 2}}], [%Diagnostico{tipo: :regla, campo: :n}]} =
               AnchoFijo.parsear(layout, <<0x00, 0x1D>>, terminador: :ninguno, modo: :tolerante)

      assert {:error, [%Diagnostico{tipo: :regla}]} =
               AnchoFijo.escribir(layout, [%{n: {501, 2}}])
    end

    test "las definiciones que no tienen sentido son un layout inválido" do
      assert {:error, [d]} = Campo.nuevo(nombre: :n, largo: 2, tipo: :empaquetado, precision: 4)
      assert d.esperado =~ "a lo más 3"

      assert {:error, [d]} = Campo.nuevo(nombre: :n, largo: 2, tipo: :empaquetado, sin_signo: :si)
      assert d.esperado == ":sin_signo true o false"

      assert {:error, [d]} = Campo.nuevo(nombre: :n, largo: 2, tipo: :empaquetado, nulos: ["0"])
      assert d.esperado == "ningún :nulos en un campo :empaquetado"

      assert {:error, [d]} =
               Layout.nuevo(
                 unidad: :caracteres,
                 encoding: :cp037,
                 campos: [
                   [
                     nombre: :g,
                     tipo: :grupo,
                     repetir: 2,
                     campos: [[nombre: :n, largo: 2, tipo: :empaquetado]]
                   ]
                 ]
               )

      assert d.campo == :n
      assert d.esperado =~ "unidad: :bytes"
    end

    test "viaja en el JSON del layout, con su documentación" do
      layout = Layout.nuevo!(@copybook)
      assert {:ok, ^layout} = layout |> Layout.a_json() |> Layout.desde_json()

      especificacion = Layout.documentar(layout)
      assert especificacion =~ "empaquetado (COMP-3)"
      assert especificacion =~ "signo sobreimpreso"
      assert especificacion =~ "EBCDIC IBM 037"

      sin_signo =
        Layout.nuevo!(campos: [[nombre: :n, largo: 2, tipo: :empaquetado, sin_signo: true]])

      assert Layout.documentar(sin_signo, idioma: :en) =~ "packed decimal (COMP-3) | unsigned"
    end

    test "desempaquetar/1 y empaquetar/3 son inversas" do
      check_all_inversas()
    end

    defp check_all_inversas do
      for largo <- 1..4, valor <- [0, 1, -1, 9, -9, 99, -99, 9_999_999, -9_999_999] do
        tope = Integer.pow(10, Empaquetado.digitos(largo)) - 1

        if abs(valor) <= tope do
          {:ok, bytes} = Empaquetado.empaquetar(valor, largo, false)
          assert byte_size(bytes) == largo
          assert Empaquetado.desempaquetar(bytes) == {:ok, valor}
        end
      end
    end
  end

  describe "signo: :sobreimpreso" do
    test "las veinte zonas: { y A-I positivos, } y J-R negativos" do
      c = campo(largo: 3, tipo: :entero, signo: :sobreimpreso)

      for {caracter, digito} <- Enum.zip(String.graphemes("{ABCDEFGHI"), 0..9) do
        assert Campo.extraer(c, "12" <> caracter) == {:ok, 120 + digito}
        assert Campo.formatear(c, 120 + digito, %{}) == {:ok, "12" <> caracter, []}
      end

      for {caracter, digito} <- Enum.zip(String.graphemes("}JKLMNOPQR"), 0..9) do
        assert Campo.extraer(c, "12" <> caracter) == {:ok, -(120 + digito)}
        assert Campo.formatear(c, -(120 + digito), %{}) == {:ok, "12" <> caracter, []}
      end
    end

    test "un último dígito sin zona es positivo, y el signo no ocupa posición" do
      c = campo(largo: 3, tipo: :entero, signo: :sobreimpreso)
      assert Campo.extraer(c, "125") == {:ok, 125}
      assert Campo.formatear(c, -999, %{}) == {:ok, "99R", []}
      assert Campo.formatear(c, 0, %{}) == {:ok, "00{", []}

      d = campo(largo: 6, tipo: :decimal, precision: 2, signo: :sobreimpreso)
      assert Campo.extraer(d, "01250}") == {:ok, {-12_500, 2}}
      assert Campo.formatear(d, {-12_500, 2}, %{}) == {:ok, "01250}", []}
    end

    test "un signo explícito o un último carácter que no es zona son diagnósticos" do
      c = campo(largo: 4, tipo: :entero, signo: :sobreimpreso)

      assert {:error, d} = Campo.extraer(c, "125-")
      assert d.causa_probable =~ "declare signo: :inicial o :final"
      assert d.esperado =~ "como 125{ (+1250) o 125} (-1250)"

      assert {:error, d} = Campo.extraer(c, "125S")

      assert d.causa_probable =~
               ~s(el último carácter, "S", no es un dígito ni un signo sobreimpreso)
    end
  end

  describe "multiregistro EBCDIC" do
    setup do
      detalle = [
        encoding: :cp037,
        campos: [
          [nombre: :tipo, largo: 2, tipo: :constante, valor: "02"],
          [nombre: :monto, largo: 5, tipo: :empaquetado, precision: 2]
        ]
      ]

      multi =
        Multiregistro.nuevo!(
          discriminador: [campo: :tipo],
          registros: [
            header: [
              cantidad: :uno,
              layout: [
                encoding: :cp037,
                campos: [
                  [nombre: :tipo, largo: 2, tipo: :constante, valor: "01"],
                  [nombre: :lote, largo: 5]
                ]
              ]
            ],
            detalle: [cantidad: :varios, layout: detalle],
            trailer: [
              cantidad: :uno,
              layout: [
                encoding: :cp037,
                campos: [
                  [nombre: :tipo, largo: 2, tipo: :constante, valor: "09"],
                  [nombre: :total, largo: 5, tipo: :empaquetado, precision: 2]
                ]
              ]
            ]
          ],
          controles: [[en: :trailer, campo: :total, suma: {:detalle, :monto}]]
        )

      %{multi: multi}
    end

    test "el código de tipo se compara en EBCDIC, y el archivo hace ida y vuelta", %{multi: multi} do
      registros = [
        header: %{lote: "L0001"},
        detalle: %{monto: {125_050, 2}},
        detalle: %{monto: {-50, 2}}
      ]

      assert {:ok, contenido, []} =
               AnchoFijo.escribir(multi, registros ++ [trailer: %{}], terminador: :ninguno)

      assert binary_part(contenido, 0, 2) == <<0xF0, 0xF1>>
      assert binary_part(contenido, 7, 2) == <<0xF0, 0xF2>>
      assert binary_part(contenido, 21, 2) == <<0xF0, 0xF9>>

      assert {:ok, leidos, []} = AnchoFijo.parsear(multi, contenido, terminador: :ninguno)

      assert [
               {:header, %{lote: "L0001"}},
               {:detalle, %{monto: {125_050, 2}}},
               {:detalle, %{monto: {-50, 2}}},
               {:trailer, %{total: {125_000, 2}}}
             ] = leidos
    end
  end

  describe "por propiedades" do
    property "un layout EBCDIC con empaquetados y sobreimpresos hace el viaje de ida y vuelta" do
      layout =
        Layout.nuevo!(
          encoding: :cp1047,
          campos: [
            [nombre: :nombre, largo: 6],
            [nombre: :importe, largo: 5, tipo: :empaquetado, precision: 2],
            [nombre: :contador, largo: 2, tipo: :empaquetado, sin_signo: true, opcional: true],
            [nombre: :cuotas, largo: 3, tipo: :entero, signo: :sobreimpreso],
            [nombre: :saldo, largo: 7, tipo: :decimal, precision: 2, signo: :sobreimpreso],
            [nombre: :acotado, largo: 3, tipo: :empaquetado, rango: {-100, 100}]
          ]
        )

      check all(registro <- Generadores.registro(layout)) do
        assert_round_trip(layout, registro, terminador: :ninguno)
      end
    end

    property "una línea rota se diagnostica en el campo roto, también en EBCDIC" do
      layout = Layout.nuevo!(@copybook)

      check all(%{linea: linea, campo: campo} <- Generadores.linea_invalida(layout)) do
        layout |> AnchoFijo.parsear(linea, terminador: :ninguno) |> assert_diagnostico(campo: campo)
      end
    end
  end
end
