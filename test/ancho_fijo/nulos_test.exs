defmodule AnchoFijo.NulosTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias AnchoFijo.Campo
  alias AnchoFijo.Diagnostico
  alias AnchoFijo.Layout
  alias AnchoFijo.Test.Generadores

  @layout Layout.nuevo!(
            campos: [
              [nombre: :vence, largo: 8, tipo: :fecha, formato: :aaaammdd, nulos: ["99999999"]],
              [
                nombre: :alta,
                largo: 10,
                tipo: :fecha,
                formato: "AAAA-MM-DD",
                nulos: ["0001-01-01"]
              ],
              [nombre: :estado, largo: 6, nulos: ["N/A", "-"]],
              [nombre: :saldo, largo: 5, tipo: :entero, nulos: ["*****"]]
            ]
          )

  describe "al leer" do
    test "un centinela es nil, aunque el campo no sea opcional" do
      assert AnchoFijo.parsear(@layout, "999999990001-01-01N/A   *****\n") ==
               {:ok, [%{vence: nil, alta: nil, estado: nil, saldo: nil}], []}
    end

    test "cualquiera de los centinelas de la lista, comparado sin el relleno" do
      assert {:ok, [%{estado: nil}], []} =
               AnchoFijo.parsear(@layout, "202612312026-12-24  -   00012\n")
    end

    test "lo que no es un centinela se lee como siempre" do
      assert AnchoFijo.parsear(@layout, "202612312026-12-24ACTIVO00012\n") ==
               {:ok, [%{vence: ~D[2026-12-31], alta: ~D[2026-12-24], estado: "ACTIVO", saldo: 12}],
                []}
    end

    test "sin nulos:, 99999999 sigue siendo una fecha inválida y 0001-01-01 el año 1" do
      layout = [
        campos: [
          [nombre: :vence, largo: 8, tipo: :fecha, formato: :aaaammdd],
          [nombre: :alta, largo: 10, tipo: :fecha, formato: "AAAA-MM-DD"]
        ]
      ]

      assert {:ok, [], [%Diagnostico{campo: :vence}]} =
               AnchoFijo.parsear(layout, "999999990001-01-01\n", modo: :tolerante)

      assert {:ok, [%{alta: ~D[0001-01-01]}], []} =
               AnchoFijo.parsear(layout, "202612310001-01-01\n")
    end

    test "un blanco en un campo con nulos: y sin :opcional sigue siendo un diagnóstico" do
      assert {:error, [%Diagnostico{campo: :vence}]} =
               AnchoFijo.parsear(@layout, "        2026-12-24ACTIVO00012\n")
    end

    test "un campo nil por centinela cuenta como ausente para requerido_si:" do
      layout = [
        campos: [
          [nombre: :tipo, largo: 1],
          [
            nombre: :vence,
            largo: 8,
            tipo: :fecha,
            formato: :aaaammdd,
            nulos: ["99999999"],
            requerido_si: [campo: :tipo, en: ["P"]]
          ]
        ]
      ]

      assert {:ok, [%{vence: nil}], [%Diagnostico{tipo: :regla, campo: :vence}]} =
               AnchoFijo.parsear(layout, "P99999999\n", modo: :tolerante)

      assert {:error, [%Diagnostico{tipo: :regla}]} = AnchoFijo.parsear(layout, "P99999999\n")

      assert {:ok, [%{vence: nil}], []} = AnchoFijo.parsear(layout, "X99999999\n")
    end
  end

  describe "al escribir" do
    test "nil sale como el primer centinela, relleno como el campo" do
      assert AnchoFijo.escribir(@layout, [%{}]) == {:ok, "999999990001-01-01N/A   *****\n", []}
    end

    test "con por_defecto:, nil sale como el default" do
      layout = [campos: [[nombre: :n, largo: 3, tipo: :entero, nulos: ["999"], por_defecto: 0]]]
      assert AnchoFijo.escribir(layout, [%{n: nil}]) == {:ok, "000\n", []}
    end

    test "con opcional: true, nil sale como el centinela y no en blanco" do
      layout = [campos: [[nombre: :n, largo: 3, tipo: :entero, opcional: true, nulos: ["999"]]]]
      assert AnchoFijo.escribir(layout, [%{n: nil}]) == {:ok, "999\n", []}
      assert AnchoFijo.parsear(layout, "   \n") == {:ok, [%{n: nil}], []}
    end

    test "un valor que se escribiría como un centinela es un diagnóstico" do
      assert {:error, [diagnostico]} =
               AnchoFijo.escribir(@layout, [
                 %{vence: ~D[2026-12-31], alta: ~D[0001-01-01], estado: "OK", saldo: 1}
               ])

      assert diagnostico.campo == :alta

      assert Diagnostico.mensaje(diagnostico) =~
               ~s(se escribiría "0001-01-01", que el campo declara como "sin valor")

      assert {:error, [%Diagnostico{campo: :estado}]} =
               AnchoFijo.escribir(@layout, [%{estado: "  N/A"}])
    end

    test "en un campo sensible el diagnóstico sale marcado y redactado" do
      layout = [campos: [[nombre: :cuenta, largo: 4, sensible: true, nulos: ["----"]]]]
      assert {:error, [diagnostico]} = AnchoFijo.escribir(layout, [%{cuenta: "----"}])
      assert diagnostico.sensible
      assert Diagnostico.mensaje(diagnostico) =~ "llegaron <4 caracteres"
    end
  end

  describe "el layout" do
    test "nulos: tiene que ser una lista no vacía de textos que quepan" do
      for malo <- ["99999999", [], [""], ["   "], ["123456789"], [1]] do
        assert {:error, [%Diagnostico{tipo: :layout, campo: :f}]} =
                 Campo.nuevo(nombre: :f, posicion: 1, largo: 8, nulos: malo),
               "#{inspect(malo)} debía ser inválido"
      end
    end

    test "solo en campos de dato" do
      assert {:error, [%Diagnostico{esperado: ":nulos solo en campos de dato"}]} =
               Campo.nuevo(nombre: :f, posicion: 1, largo: 2, tipo: :relleno, nulos: ["XX"])

      assert {:error, [%Diagnostico{esperado: ":nulos solo en campos de dato"}]} =
               Campo.nuevo(
                 nombre: :f,
                 posicion: 1,
                 largo: 2,
                 tipo: :constante,
                 valor: "AB",
                 nulos: ["XX"]
               )
    end

    test "un por_defecto: que se escribiría como un centinela no es un default" do
      assert {:error, [%Diagnostico{tipo: :layout, campo: :n} = diagnostico]} =
               Campo.nuevo(
                 nombre: :n,
                 posicion: 1,
                 largo: 3,
                 tipo: :entero,
                 nulos: ["999"],
                 por_defecto: 999
               )

      assert diagnostico.causa_probable =~ "sin valor"
    end

    test "va y vuelve como JSON y aparece en la especificación y en inspect" do
      mapa = Layout.a_mapa(@layout)
      assert hd(mapa["campos"])["nulos"] == ["99999999"]
      assert Layout.desde_mapa(mapa) == {:ok, @layout}

      json = AnchoFijo.Json.codificar(mapa)
      assert {:ok, decodificado} = AnchoFijo.Json.decodificar(json)
      assert Layout.desde_mapa(decodificado) == {:ok, @layout}

      assert Layout.documentar(@layout) =~ ~s(sin valor si es "N/A", "-")
      assert inspect(hd(@layout.campos)) =~ ~s(nulos: ["99999999"])
    end
  end

  describe "round-trip" do
    property "los generadores producen nil y valores que no chocan con un centinela" do
      layout =
        Layout.nuevo!(
          campos: [
            [nombre: :d, largo: 1, tipo: :entero, nulos: ["9"]],
            [nombre: :t, largo: 3, nulos: ["---"]]
          ]
        )

      check all(registro <- Generadores.registro(layout)) do
        assert {:ok, contenido, []} = AnchoFijo.escribir(layout, [registro])
        assert AnchoFijo.parsear(layout, contenido) == {:ok, [registro], []}
        refute registro.d == 9
      end
    end
  end
end
