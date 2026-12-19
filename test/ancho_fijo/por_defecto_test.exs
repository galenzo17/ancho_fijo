defmodule AnchoFijo.PorDefectoTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias AnchoFijo.Campo
  alias AnchoFijo.Layout
  alias AnchoFijo.Monto
  alias AnchoFijo.Multiregistro
  alias AnchoFijo.Test.Generadores

  @layout Layout.nuevo!(
            campos: [
              [nombre: :n, largo: 3, tipo: :entero, por_defecto: 0],
              [nombre: :m, largo: 5, tipo: :decimal, precision: 2, por_defecto: {150, 2}],
              [nombre: :e, largo: 4, por_defecto: "OK"],
              [nombre: :f, largo: 8, tipo: :fecha, formato: :aaaammdd, por_defecto: ~D[2000-01-01]],
              [nombre: :o, largo: 2, tipo: :entero, opcional: true, por_defecto: 7]
            ]
          )

  test "se escribe si el campo falta o es nil, y el valor del registro manda" do
    assert AnchoFijo.escribir(@layout, [%{}]) == {:ok, "00000150OK  2000010107\n", []}
    assert AnchoFijo.escribir(@layout, [%{n: nil, o: nil}]) == {:ok, "00000150OK  2000010107\n", []}

    assert AnchoFijo.escribir(@layout, [%{n: 9, e: "", o: 0}]) ==
             {:ok, "00900150    2000010100\n", []}
  end

  test "leer no cambia: un blanco opcional sigue siendo nil" do
    assert {:ok, [%{o: nil}], []} = AnchoFijo.parsear(@layout, "00000150OK  20000101  \n")
  end

  test "se valida al construir: tipo, largo y reglas" do
    for opts <- [
          [tipo: :entero, largo: 3, por_defecto: "0"],
          [tipo: :entero, largo: 3, por_defecto: 1000],
          [tipo: :entero, largo: 3, por_defecto: 5, rango: {10, 20}],
          [largo: 2, por_defecto: "ABC"],
          [tipo: :rut, largo: 10, por_defecto: "12345678-0"]
        ] do
      assert {:error, [d]} = Campo.nuevo([nombre: :x] ++ opts)
      assert d.campo == :x and d.esperado =~ "un :por_defecto que el campo pueda escribir"
    end

    for opts <- [
          [tipo: :constante, valor: "A", largo: 1, por_defecto: "A"],
          [tipo: :relleno, largo: 1, por_defecto: " "],
          [tipo: :grupo, repetir: 1, campos: [[nombre: :a, largo: 1]], por_defecto: [%{}]]
        ] do
      assert {:error, [d]} = Campo.nuevo([nombre: :x] ++ opts)
      assert d.esperado == ":por_defecto solo en campos de dato"
    end
  end

  test "las condiciones cruzadas ven el valor por defecto" do
    layout =
      Layout.nuevo!(
        campos: [
          [nombre: :tipo, largo: 1, por_defecto: "B"],
          [nombre: :x, largo: 1, opcional: true, requerido_si: [campo: :tipo, en: ["B"]]]
        ]
      )

    assert {:error, [%{campo: :x}]} = AnchoFijo.escribir(layout, [%{}])
    assert {:ok, "A \n", []} = AnchoFijo.escribir(layout, [%{tipo: "A"}])
  end

  test "en un grupo y en el campo que elige una variante" do
    layout =
      Layout.nuevo!(
        campos: [
          [nombre: :t, largo: 1, por_defecto: "1"],
          [
            nombre: :v,
            tipo: :variante,
            segun: :t,
            variantes: %{"1" => [[nombre: :a, largo: 2, por_defecto: "ZZ"]]}
          ],
          [
            nombre: :g,
            tipo: :grupo,
            repetir: 2,
            campos: [[nombre: :n, largo: 2, tipo: :entero, por_defecto: 3]]
          ]
        ]
      )

    assert AnchoFijo.escribir(layout, [%{v: %{}, g: [%{}, %{n: 4}]}]) == {:ok, "1ZZ0304\n", []}
  end

  describe "en un multiregistro" do
    defp multi(opts) do
      Multiregistro.nuevo!(
        discriminador: [posicion: 1, largo: 1],
        registros: [
          detalle: [
            valor: "D",
            cantidad: :varios,
            layout: [
              campos: [
                [nombre: :c, largo: 1, tipo: :constante, valor: "D"],
                [nombre: :monto, largo: 5, tipo: :decimal, moneda: :clp, por_defecto: 10]
              ]
            ]
          ],
          trailer: [
            valor: "T",
            cantidad: :uno,
            layout: [
              campos: [
                [nombre: :c, largo: 1, tipo: :constante, valor: "T"],
                [nombre: :total, largo: 5, tipo: :decimal, moneda: :clp] ++ opts
              ]
            ]
          ]
        ],
        controles: [[en: :trailer, campo: :total, suma: {:detalle, :monto}]]
      )
    end

    test "el trailer suma lo que se escribe, y el archivo se vuelve a leer" do
      registros = [{:detalle, %{}}, {:detalle, %{monto: Monto.nuevo(5, 0, :clp)}}, {:trailer, %{}}]

      for opts <- [[], [por_defecto: 0]] do
        multi = multi(opts)
        assert {:ok, "D00010\nD00005\nT00015\n" = texto, []} = AnchoFijo.escribir(multi, registros)
        assert {:ok, _, []} = AnchoFijo.parsear(multi, texto)
      end
    end
  end

  test "se serializa con cada tipo y un valor ilegible es un diagnóstico" do
    assert {:ok, vuelto} = @layout |> Layout.a_json() |> Layout.desde_json()
    assert vuelto == @layout

    mapa = %{
      "campos" => [
        %{
          "nombre" => "f",
          "largo" => 8,
          "tipo" => "fecha",
          "formato" => "aaaammdd",
          "por_defecto" => "ayer"
        }
      ]
    }

    assert {:error, [d]} = Layout.desde_mapa(mapa)
    assert d.campo == :f and d.esperado =~ ~s("por_defecto")
  end

  test "aparece en la documentación y en inspect" do
    assert Layout.documentar(@layout) =~ "por defecto 0"
    assert Layout.documentar(@layout, idioma: :en) =~ "default 0"
    assert inspect(Layout.campo(@layout, :n)) == "#AnchoFijo.Campo<:n 1-3 :entero por_defecto: 0>"
  end

  property "lo generado con opcional y por_defecto conserva el round-trip" do
    check all(registro <- Generadores.registro(@layout)) do
      assert {:ok, texto, _} = AnchoFijo.escribir(@layout, [registro])
      assert {:ok, [^registro], _} = AnchoFijo.parsear(@layout, texto)
    end
  end
end
