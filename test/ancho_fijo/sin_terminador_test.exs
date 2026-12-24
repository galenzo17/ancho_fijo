defmodule AnchoFijo.SinTerminadorTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import AnchoFijo.Generadores

  alias AnchoFijo.Diagnostico
  alias AnchoFijo.Traza

  @layout AnchoFijo.Layout.nuevo!(
            campos: [[nombre: :sigla, largo: 3], [nombre: :saldo, largo: 6, tipo: :entero]]
          )

  defp ruta_temporal(contenido) do
    ruta = Path.join(System.tmp_dir!(), "recfm_f_#{System.unique_integer([:positive])}.dat")
    File.write!(ruta, contenido)
    on_exit(fn -> File.rm(ruta) end)
    ruta
  end

  defp registros(stream) do
    Enum.map(stream, fn {:ok, registro, []} -> registro end)
  end

  describe "parsear/3 con terminador: :ninguno" do
    test "corta cada largo del layout" do
      assert AnchoFijo.parsear(@layout, "CLP001234USD000567EUR000001", terminador: :ninguno) ==
               {:ok,
                [
                  %{sigla: "CLP", saldo: 1234},
                  %{sigla: "USD", saldo: 567},
                  %{sigla: "EUR", saldo: 1}
                ], []}
    end

    test "un \\r o un \\n dentro de un registro es un dato, no un terminador" do
      layout = [
        campos: [
          [nombre: :a, largo: 2],
          [nombre: :hueco, largo: 2, tipo: :relleno],
          [nombre: :b, largo: 2]
        ]
      ]

      assert {:ok, [%{a: "AB", b: "CD"}, %{a: "EF", b: "GH"}], []} =
               AnchoFijo.parsear(layout, "AB\r\nCDEF\n\nGH", terminador: :ninguno)

      assert {:ok, [%{__traza__: %Traza{largo: 6}}, %{__traza__: %Traza{offset: 6, largo: 6}}], []} =
               AnchoFijo.parsear(layout, "AB\r\nCDEF\n\nGH", terminador: :ninguno, traza: true)
    end

    test "un resto final más corto es un diagnóstico de largo con su número de registro" do
      assert {:error, [%Diagnostico{tipo: :largo_de_linea, linea: 3}]} =
               AnchoFijo.parsear(@layout, "CLP001234USD000567EUR", terminador: :ninguno)

      assert {:ok, [_, _], [%Diagnostico{linea: 3, recibido: "3"}]} =
               AnchoFijo.parsear(@layout, "CLP001234USD000567EUR",
                 terminador: :ninguno,
                 modo: :tolerante
               )
    end

    test "un salto de línea final se descarta, y sin omitir_vacias es un diagnóstico" do
      for final <- ["\n", "\r\n", "\r"] do
        assert {:ok, [_, _], []} =
                 AnchoFijo.parsear(@layout, "CLP001234USD000567" <> final, terminador: :ninguno)
      end

      assert {:error, [%Diagnostico{linea: 3}]} =
               AnchoFijo.parsear(@layout, "CLP001234USD000567\n",
                 terminador: :ninguno,
                 omitir_vacias: false
               )
    end

    test "un archivo vacío no tiene registros" do
      assert AnchoFijo.parsear(@layout, "", terminador: :ninguno) == {:ok, [], []}
    end

    test "saltar cuenta registros" do
      assert {:ok, [%{sigla: "USD"}], []} =
               AnchoFijo.parsear(@layout, "HDR000000USD000567", terminador: :ninguno, saltar: 1)
    end

    test "sobre una ruta" do
      ruta = ruta_temporal("CLP001234USD000567")

      assert {:ok, [%{sigla: "CLP"}, %{sigla: "USD"}], []} =
               AnchoFijo.parsear(@layout, ruta, terminador: :ninguno)
    end

    test "con traza, el offset de cada registro es su byte de inicio" do
      assert {:ok, registros, []} =
               AnchoFijo.parsear(@layout, "CLP001234USD000567", terminador: :ninguno, traza: true)

      assert Enum.map(registros, &{&1.__traza__.linea, &1.__traza__.offset, &1.__traza__.largo}) ==
               [{1, 0, 9}, {2, 9, 9}]
    end

    test "un BOM va con el primer registro: :ignorar lo salta y :rechazar lo nombra" do
      contenido = <<0xEF, 0xBB, 0xBF>> <> "CLP001234USD000567"

      assert {:ok, [%{sigla: "CLP"}, %{sigla: "USD"}], [%Diagnostico{tipo: :encoding}]} =
               AnchoFijo.parsear(@layout, contenido, terminador: :ninguno, bom: :ignorar)

      assert {:error, [diagnostico]} = AnchoFijo.parsear(@layout, contenido, terminador: :ninguno)
      assert diagnostico.linea == 1
      assert Diagnostico.mensaje(diagnostico) =~ "BOM"

      assert {:ok, [%{__traza__: %Traza{offset: 0, largo: 12}}, %{__traza__: %Traza{offset: 12}}],
              _advertencias} =
               AnchoFijo.parsear(@layout, contenido,
                 terminador: :ninguno,
                 bom: :ignorar,
                 traza: true
               )
    end

    test "con unidad: :caracteres sirve si el encoding es de un byte por carácter" do
      layout = [encoding: :latin1, unidad: :caracteres, campos: [[nombre: :n, largo: 4]]]

      assert {:ok, [%{n: "PEÑA"}, %{n: "SOTO"}], []} =
               AnchoFijo.parsear(layout, <<"PE", 0xD1, "ASOTO">>, terminador: :ninguno)
    end

    test "con unidad: :caracteres en UTF-8 no hay largo fijo en bytes: ArgumentError" do
      layout = [unidad: :caracteres, campos: [[nombre: :n, largo: 4]]]

      assert_raise ArgumentError, ~r/unidad: :caracteres y encoding: :utf8/, fn ->
        AnchoFijo.parsear(layout, "PEÑASOTO", terminador: :ninguno)
      end

      assert_raise ArgumentError, ~r/unidad: :caracteres/, fn ->
        AnchoFijo.stream(layout, "PEÑASOTO", terminador: :ninguno)
      end
    end

    test "un valor desconocido es un ArgumentError" do
      assert_raise ArgumentError, ~r/:terminador espera :auto o :ninguno/, fn ->
        AnchoFijo.parsear(@layout, "CLP001234", terminador: :lf)
      end
    end

    test "sin la opción, el archivo es una sola línea del doble de largo, como antes" do
      assert {:error, [%Diagnostico{linea: 1, recibido: "18"}]} =
               AnchoFijo.parsear(@layout, "CLP001234USD000567")
    end
  end

  describe "registros de menos de tres bytes" do
    test "un archivo más corto que un BOM también se corta" do
      layout = [campos: [[nombre: :c, largo: 1]]]

      assert AnchoFijo.parsear(layout, "ab", terminador: :ninguno) ==
               {:ok, [%{c: "a"}, %{c: "b"}], []}

      assert layout |> AnchoFijo.stream(["a", "b"], terminador: :ninguno) |> registros() ==
               [%{c: "a"}, %{c: "b"}]

      assert AnchoFijo.parsear([campos: [[nombre: :c, largo: 2]]], "ab", terminador: :ninguno) ==
               {:ok, [%{c: "ab"}], []}
    end

    test "un BOM con menos de un registro detrás es un diagnóstico de la línea 1 que lo nombra" do
      assert {:error, [diagnostico]} =
               AnchoFijo.parsear(@layout, <<0xEF, 0xBB, 0xBF, "CLP">>, terminador: :ninguno)

      assert diagnostico.linea == 1
      assert Diagnostico.mensaje(diagnostico) =~ "BOM"
    end
  end

  describe "stream/3 con terminador: :ninguno" do
    test "sobre un binario, una ruta y un enumerable de bloques que parten registros" do
      contenido = "CLP001234USD000567EUR000001"
      esperados = ["CLP", "USD", "EUR"]

      assert @layout
             |> AnchoFijo.stream(contenido, terminador: :ninguno)
             |> registros()
             |> Enum.map(& &1.sigla) ==
               esperados

      ruta = ruta_temporal(contenido)

      assert @layout
             |> AnchoFijo.stream(ruta, terminador: :ninguno)
             |> registros()
             |> Enum.map(& &1.sigla) ==
               esperados

      bloques = ["CL", "P001234U", "SD00056", "7EUR000001"]

      assert @layout
             |> AnchoFijo.stream(bloques, terminador: :ninguno)
             |> registros()
             |> Enum.map(& &1.sigla) ==
               esperados
    end

    test "un archivo más grande que un bloque de lectura" do
      cantidad = 20_000
      contenido = String.duplicate("CLP001234", cantidad)
      ruta = ruta_temporal(contenido)

      assert @layout |> AnchoFijo.stream(ruta, terminador: :ninguno) |> Enum.count() == cantidad

      assert {:ok, leidos, []} = AnchoFijo.parsear(@layout, ruta, terminador: :ninguno)
      assert length(leidos) == cantidad
    end

    test "con traza, los offsets son los mismos que en parsear/3" do
      ruta = ruta_temporal(<<0xEF, 0xBB, 0xBF>> <> "CLP001234USD000567")
      opts = [terminador: :ninguno, bom: :ignorar, traza: true]

      {:ok, de_parsear, _} = AnchoFijo.parsear(@layout, ruta, opts)

      de_stream =
        @layout
        |> AnchoFijo.stream(ruta, opts)
        |> Enum.map(fn {:ok, registro, _advertencias} -> registro end)

      assert de_stream == de_parsear
      assert Enum.map(de_stream, & &1.__traza__.offset) == [0, 12]
    end

    test "el resto corto es el último elemento, con su diagnóstico" do
      assert [{:ok, _, []}, {:error, [%Diagnostico{linea: 2}]}] =
               @layout |> AnchoFijo.stream("CLP001234USD", terminador: :ninguno) |> Enum.to_list()
    end
  end

  describe "Multiregistro" do
    @multi AnchoFijo.Multiregistro.nuevo!(
             discriminador: [posicion: 1, largo: 1],
             registros: [
               h: [
                 valor: "H",
                 cantidad: :uno,
                 layout: [campos: [[nombre: :t, largo: 1], [nombre: :fecha, largo: 8]]]
               ],
               d: [
                 valor: "D",
                 cantidad: :varios,
                 layout: [
                   campos: [[nombre: :t, largo: 1], [nombre: :monto, largo: 8, tipo: :entero]]
                 ]
               ]
             ]
           )

    test "lee header y detalles pegados si todos los tipos miden lo mismo" do
      contenido = "H20261224D00000100D00000200"

      assert {:ok, [{:h, %{fecha: "20261224"}}, {:d, %{monto: 100}}, {:d, %{monto: 200}}], []} =
               AnchoFijo.parsear(@multi, contenido, terminador: :ninguno)

      assert [{:ok, {:h, _}, []}, {:ok, {:d, _}, []}, {:ok, {:d, _}, []}] =
               @multi |> AnchoFijo.stream(contenido, terminador: :ninguno) |> Enum.to_list()
    end

    test "si los tipos miden distinto, no hay dónde cortar: ArgumentError" do
      multi =
        AnchoFijo.Multiregistro.nuevo!(
          discriminador: [posicion: 1, largo: 1],
          registros: [
            h: [
              valor: "H",
              cantidad: :uno,
              layout: [campos: [[nombre: :t, largo: 1], [nombre: :f, largo: 4]]]
            ],
            d: [
              valor: "D",
              cantidad: :varios,
              layout: [campos: [[nombre: :t, largo: 1], [nombre: :m, largo: 8]]]
            ]
          ]
        )

      assert_raise ArgumentError, ~r/:h mide 5, :d mide 9/, fn ->
        AnchoFijo.parsear(multi, "H2026D00000001", terminador: :ninguno)
      end

      assert_raise ArgumentError, ~r/midan lo mismo/, fn ->
        AnchoFijo.stream(multi, "H2026D00000001", terminador: :ninguno)
      end
    end
  end

  describe "detectar/2" do
    test "una sola línea que mide un múltiplo del layout sugiere terminador: :ninguno" do
      assert {:ok, reporte} = AnchoFijo.detectar("CLP001234USD000567EUR000001", layout: @layout)
      assert Enum.any?(reporte.observaciones, &(&1 =~ "terminador: :ninguno"))
      assert [diagnostico] = AnchoFijo.Detector.contrastar(reporte, @layout)
      assert diagnostico.causa_probable =~ "mide 3 registros del layout"
    end

    test "con la muestra truncada, alcanza con que mida más que un registro" do
      contenido = String.duplicate("CLP001234", 100)
      assert {:ok, reporte} = AnchoFijo.detectar(contenido, layout: @layout, bytes: 50)
      assert [diagnostico] = AnchoFijo.Detector.contrastar(reporte, @layout)
      assert diagnostico.causa_probable =~ "terminador: :ninguno"
    end

    test "si no es múltiplo, es el desajuste de siempre" do
      assert {:ok, reporte} = AnchoFijo.detectar("CLP001234USD0005", layout: @layout)
      assert [diagnostico] = AnchoFijo.Detector.contrastar(reporte, @layout)
      refute diagnostico.causa_probable =~ "terminador: :ninguno"
    end

    test "con terminadores no se sugiere aunque el largo sea múltiplo" do
      assert {:ok, reporte} = AnchoFijo.detectar("CLP001234USD000567\n", layout: @layout)
      assert [diagnostico] = AnchoFijo.Detector.contrastar(reporte, @layout)
      refute diagnostico.causa_probable =~ "terminador: :ninguno"
    end
  end

  describe "round-trip" do
    property "lo que escribir/3 escribe sin terminador, parsear/3 y stream/3 lo leen igual" do
      check all(
              %{layout: layout, registro: registro} <- layout_con_registro(),
              repeticiones <- integer(0..5)
            ) do
        registros = List.duplicate(registro, repeticiones)

        assert {:ok, contenido, []} = AnchoFijo.escribir(layout, registros, terminador: :ninguno)
        assert AnchoFijo.parsear(layout, contenido, terminador: :ninguno) == {:ok, registros, []}

        assert layout |> AnchoFijo.stream(contenido, terminador: :ninguno) |> registros() ==
                 registros
      end
    end

    property "cortar_registros/2 corta cada largo bytes y no pierde ni agrega ninguno" do
      check all(
              largo <- integer(1..6),
              datos <- string([?a, ?b, ?\r, ?\n, 0], max_length: 40),
              cortes <- list_of(integer(0..40), max_length: 6)
            ) do
        registros =
          datos
          |> partir(Enum.sort(cortes))
          |> AnchoFijo.Entrada.cortar_registros(largo)
          |> Enum.to_list()

        {completos, ultimo} = Enum.split(registros, -1)

        assert Enum.all?(completos, &(byte_size(&1) == largo))
        assert Enum.all?(ultimo, &(byte_size(&1) <= largo))

        # Lo único que se descarta es un resto final hecho solo de saltos.
        resto =
          binary_part(datos, div(byte_size(datos), largo) * largo, rem(byte_size(datos), largo))

        if resto != "" and String.replace(resto, ["\r", "\n"], "") == "",
          do: assert(Enum.join(registros) <> resto == datos),
          else: assert(Enum.join(registros) == datos)
      end
    end

    property "cortar_registros/2 da los mismos registros con cualquier partición en bloques" do
      check all(
              largo <- integer(1..6),
              datos <- binary(max_length: 40),
              cortes <- list_of(integer(0..40), max_length: 6)
            ) do
        bloques = partir(datos, Enum.sort(cortes))

        assert bloques |> AnchoFijo.Entrada.cortar_registros(largo) |> Enum.to_list() ==
                 [datos] |> AnchoFijo.Entrada.cortar_registros(largo) |> Enum.to_list()
      end
    end
  end

  defp partir(datos, cortes) do
    {bloques, resto, _} =
      Enum.reduce(cortes, {[], datos, 0}, fn corte, {bloques, resto, hecho} ->
        n = min(max(corte - hecho, 0), byte_size(resto))
        bloque = binary_part(resto, 0, n)
        siguiente = binary_part(resto, n, byte_size(resto) - n)
        {[bloque | bloques], siguiente, hecho + n}
      end)

    Enum.reverse([resto | bloques])
  end
end
