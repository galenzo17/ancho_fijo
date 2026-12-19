defmodule AnchoFijo.TransliterarTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias AnchoFijo.Campo
  alias AnchoFijo.Diagnostico
  alias AnchoFijo.Layout
  alias AnchoFijo.Transcodificacion

  defp campo(opts), do: Campo.nuevo!([nombre: :t, posicion: 1, transliterar: true] ++ opts)

  test "quita tildes, reemplaza letras y signos, y acepta las dos formas Unicode" do
    assert Transcodificacion.transliterar("áéíóúüñçÀÊÕ") == {:ok, "aeiouuncAEO"}
    assert Transcodificacion.transliterar(String.normalize("Ñandú", :nfd)) == {:ok, "Nandu"}
    assert Transcodificacion.transliterar("Øre – “ß”…") == {:ok, ~s(Ore - "ss"...)}
    assert Transcodificacion.transliterar("ǿ") == {:ok, "o"}
    assert Transcodificacion.transliterar("") == {:ok, ""}
  end

  test "lo que no tiene equivalente se reporta, también bytes que no son UTF-8" do
    assert Transcodificacion.transliterar("año 漢") == {:error, %{posicion: 5, caracter: "漢"}}
    assert Transcodificacion.transliterar("a\u0301€") == {:error, %{posicion: 2, caracter: "€"}}
    assert {:error, %{posicion: 2}} = Transcodificacion.transliterar("a" <> <<0xF1>>)
  end

  test "el largo se mide después de transliterar" do
    assert Campo.formatear(campo(largo: 5), "Ñandú") == {:ok, "Nandu", []}
    assert Campo.formatear(campo(largo: 7), "Straße") == {:ok, "Strasse", []}
    assert {:error, %Diagnostico{}} = Campo.formatear(campo(largo: 6), "Straße")
  end

  test "las reglas miran el texto ya transliterado, también las cruzadas" do
    assert Campo.formatear(campo(largo: 5, patron: ~r/\A[A-Z]+\z/), "ÑUÑOA") == {:ok, "NUNOA", []}

    layout =
      Layout.nuevo!(
        campos: [
          [nombre: :pais, largo: 4, transliterar: true],
          [nombre: :b, largo: 1, opcional: true, requerido_si: [campo: :pais, en: ["PERU"]]]
        ]
      )

    assert {:error, [%Diagnostico{campo: :b}]} = AnchoFijo.escribir(layout, [%{pais: "PERÚ"}])
  end

  test "un carácter sin equivalente es un diagnóstico, redactado si el campo es sensible" do
    assert {:error, d} = Campo.formatear(campo(largo: 9), "Pago 10€")
    assert d.tipo == :encoding
    assert Diagnostico.mensaje(d) =~ ~s("€" en el carácter 8)

    assert {:error, d} = Campo.formatear(campo(largo: 9, sensible: true), "Juana 漢")
    refute Diagnostico.mensaje(d) =~ "Juana"
    refute Diagnostico.mensaje(d) =~ "漢"
    refute inspect(d) =~ "Juana"
  end

  test "sin la opción nada cambia, y leer tampoco" do
    assert Campo.formatear(Campo.nuevo!(nombre: :t, posicion: 1, largo: 7), "Ñandú") ==
             {:ok, "Ñandú", []}

    assert Campo.extraer(campo(largo: 7), "Ñandú") == {:ok, "Ñandú"}
  end

  test "la definición" do
    assert {:error, [d]} = Campo.nuevo(nombre: :t, largo: 3, transliterar: :si)
    assert d.esperado == ":transliterar true o false"
    assert {:error, [d]} = Campo.nuevo(nombre: :t, largo: 3, tipo: :entero, transliterar: true)
    assert d.esperado == ":transliterar solo en campos :texto"
  end

  property "el resultado es siempre ASCII, y transliterar ASCII no cambia nada" do
    check all(texto <- string(:printable)) do
      case Transcodificacion.transliterar(texto) do
        {:ok, ascii} ->
          assert Transcodificacion.ascii?(ascii)
          assert Transcodificacion.transliterar(ascii) == {:ok, ascii}

        {:error, %{posicion: posicion, caracter: caracter}} ->
          assert String.at(texto, posicion - 1) == caracter
      end
    end
  end
end
