defmodule AnchoFijo.DoctestTest do
  use ExUnit.Case, async: true

  doctest AnchoFijo
  doctest AnchoFijo.Campo
  doctest AnchoFijo.Detector
  doctest AnchoFijo.Diagnostico
  doctest AnchoFijo.Escritor
  doctest AnchoFijo.Identidad
  doctest AnchoFijo.Formatos
  doctest AnchoFijo.Formatos.Cnab240
  doctest AnchoFijo.Layout
  doctest AnchoFijo.Monto
  doctest AnchoFijo.Multiregistro
  doctest AnchoFijo.Parser
  doctest AnchoFijo.Rut
  doctest AnchoFijo.Transcodificacion
  doctest AnchoFijo.Traza
  doctest AnchoFijo.Tipo.Empaquetado
  doctest AnchoFijo.Copybook
end
