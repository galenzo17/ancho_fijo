defmodule Mix.Tasks.AnchoFijo.Importar do
  @shortdoc "Traduce un copybook de COBOL a un layout"

  @moduledoc """
  Lee un copybook de COBOL y escribe la definición del layout, en Elixir
  (para un `.exs`) o en JSON. Es `AnchoFijo.Copybook.importar/2` desde la
  terminal.

      $ mix ancho_fijo.importar MOVIMIENTO.cpy > layout_movimiento.exs
      $ mix ancho_fijo.importar MOVIMIENTO.cpy --formato json > movimiento.json

  El layout va a stdout. Lo que no tiene equivalente (`COMP`, `REDEFINES`,
  `OCCURS DEPENDING ON`...) va a stderr, una línea por advertencia con la
  línea del copybook: no se ignora, y el layout sale igual.

  ## Opciones

    * `--formato exs|json` — default `exs`.
    * `--registro NOMBRE` — el nivel 01 a importar, si hay más de uno.
      Default: el primero.
    * `--encoding cp037|cp1047|cp500|latin1|cp1252|utf8` — el del layout.
      Default `cp037`.

  ## Códigos de salida

    * `0` — se importó sin advertencias.
    * `1` — se importó, con advertencias en stderr.
    * `2` — no se pudo importar: la ruta no existe, el copybook no se lee o
      las opciones están mal. El motivo va a stderr.
  """

  use Mix.Task

  alias AnchoFijo.Copybook
  alias AnchoFijo.Diagnostico
  alias AnchoFijo.Layout
  alias AnchoFijo.Transcodificacion
  alias Mix.Tasks.AnchoFijo.Carga

  @opciones [formato: :string, registro: :string, encoding: :string]

  @impl Mix.Task
  def run(args) do
    Mix.Task.run("loadpaths", [])
    {opts, ruta} = interpretar!(args)

    fuente =
      case File.read(ruta) do
        {:ok, fuente} -> fuente
        {:error, motivo} -> Carga.abortar("no se pudo leer #{ruta}: #{:file.format_error(motivo)}")
      end

    case Copybook.importar(fuente, Keyword.take(opts, [:registro, :encoding])) do
      {:ok, definicion, avisos} ->
        Mix.shell().info(salida(definicion, Keyword.get(opts, :formato, "exs")))
        Enum.each(avisos, &Mix.shell().error(Diagnostico.mensaje(&1)))
        if avisos != [], do: exit({:shutdown, 1})

      {:error, diagnosticos} ->
        Carga.abortar("no se pudo importar #{ruta}:\n" <> Diagnostico.reporte(diagnosticos))
    end
  end

  defp salida(definicion, "json"), do: definicion |> Layout.nuevo!() |> Layout.a_json()

  defp salida(definicion, "exs") do
    definicion
    |> inspect(limit: :infinity, printable_limit: :infinity)
    |> Code.format_string!()
    |> IO.iodata_to_binary()
  end

  defp interpretar!(args) do
    case OptionParser.parse(args, strict: @opciones) do
      {opts, [ruta], []} ->
        {opciones(opts), ruta}

      {_opts, [], []} ->
        Carga.abortar("falta la ruta del copybook\n\n" <> uso())

      {_opts, [_ | sobran], []} ->
        Carga.abortar("sobran argumentos: #{Enum.join(sobran, " ")}\n\n" <> uso())

      {_opts, _args, invalidas} ->
        Carga.abortar(
          "opciones inválidas: #{Enum.map_join(invalidas, ", ", &elem(&1, 0))}\n\n" <> uso()
        )
    end
  end

  defp opciones(opts) do
    Enum.map(opts, fn
      {:formato, valor} when valor in ["exs", "json"] ->
        {:formato, valor}

      {:formato, valor} ->
        Carga.abortar("--formato es exs o json, llegó #{valor}\n\n" <> uso())

      {:registro, valor} ->
        {:registro, valor}

      {:encoding, valor} ->
        {:encoding, encoding(valor)}
    end)
  end

  defp encoding(valor) do
    case Enum.find(Transcodificacion.encodings(), &(Atom.to_string(&1) == valor)) do
      nil ->
        nombres = Enum.map_join(Transcodificacion.encodings(), ", ", &Atom.to_string/1)
        Carga.abortar("--encoding es uno de #{nombres}, llegó #{valor}\n\n" <> uso())

      encoding ->
        encoding
    end
  end

  defp uso do
    "uso: mix ancho_fijo.importar COPYBOOK.cpy [--formato exs|json] [--registro NOMBRE] " <>
      "[--encoding cp037]"
  end
end
