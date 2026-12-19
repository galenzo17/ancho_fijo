defmodule AnchoFijo.Tipo.Texto do
  @moduledoc """
  El tipo `:texto`: el valor es el texto del campo, ya transcodificado a UTF-8
  y recortado según `:trim` y `:relleno`.

  Es el único tipo para el que un campo en blanco sin `:opcional` es un valor
  (`""`) y no un diagnóstico: una glosa vacía es una glosa.

  ## Doble codificación

  Un texto como `operaciÃ³n` es UTF-8 que alguien decodificó como latin-1 y
  volvió a codificar. `AnchoFijo.Campo` lo detecta (ver
  `AnchoFijo.Transcodificacion.doble_codificacion/1`) y deja una
  advertencia `:doble_codificacion` con el texto reparado; con
  `reparar_doble_codificacion: true` en el campo, el valor sale reparado y
  la advertencia lo anota. Si el campo trae UTF-8 en un layout latin-1, la
  solución de fondo es `encoding: :utf8` en ese campo.

  ## Transliteración

  Con `transliterar: true`, escribir lleva el valor a ASCII antes de medirlo:
  es para el banco que rechaza el archivo por una `Ñ`. Pierde información a
  propósito, así que lo escrito no se vuelve a leer igual; por eso es una
  opción del campo y no algo que la librería haga sola.

      iex> layout = AnchoFijo.Layout.nuevo!(campos: [[nombre: :titular, largo: 10, transliterar: true]])
      iex> AnchoFijo.escribir(layout, [%{titular: "Ñandú"}])
      {:ok, "Nandu     \\n", []}
  """

  @behaviour AnchoFijo.Tipo

  alias AnchoFijo.Campo
  alias AnchoFijo.Tipo

  @impl true
  def opciones, do: [:reparar_doble_codificacion, :transliterar]

  @impl true
  def validar(%Campo{transliterar: valor}) when is_boolean(valor), do: []

  def validar(%Campo{transliterar: otro} = campo),
    do: [Tipo.falla(campo, ":transliterar true o false", otro, nil)]

  @impl true
  def leer(texto, _campo, _contexto), do: {:ok, texto}
end
