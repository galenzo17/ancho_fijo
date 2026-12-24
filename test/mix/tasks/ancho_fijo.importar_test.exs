defmodule Mix.Tasks.AnchoFijo.ImportarTest do
  # No es async: `Mix.shell/1` es global.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO
  import AnchoFijo.Fixtures, only: [ruta: 1]

  @tarea "ancho_fijo.importar"

  setup do
    shell = Mix.shell()
    Mix.shell(Mix.Shell.IO)
    on_exit(fn -> Mix.shell(shell) end)
    :ok
  end

  defp correr(args) do
    padre = self()

    salida =
      capture_io(fn ->
        errores =
          capture_io(:stderr, fn ->
            codigo =
              try do
                Mix.Task.rerun(@tarea, args)
                0
              catch
                :exit, {:shutdown, codigo} -> codigo
              end

            send(padre, {:codigo, codigo})
          end)

        send(padre, {:errores, errores})
      end)

    codigo = receive do: ({:codigo, c} -> c)
    errores = receive do: ({:errores, e} -> e)
    {codigo, salida, errores}
  end

  test "escribe un .exs que evalúa a un layout válido" do
    {0, salida, ""} = correr([ruta("movimiento.cpy")])
    {definicion, _} = Code.eval_string(salida)
    assert AnchoFijo.Layout.nuevo!(definicion).largo == 55
    assert salida =~ "tipo: :empaquetado"
  end

  test "en JSON, con otro encoding" do
    {0, salida, ""} = correr([ruta("movimiento.cpy"), "--formato", "json", "--encoding", "latin1"])
    assert {:ok, layout} = AnchoFijo.Layout.desde_json(salida)
    assert layout.encoding == :latin1
  end

  @tag :tmp_dir
  test "las advertencias van a stderr con su línea, y el código es 1", %{tmp_dir: dir} do
    copybook = Path.join(dir, "r.cpy")
    File.write!(copybook, "01 R.\n   05 A PIC S9(4) COMP.\n   05 B PIC X.\n")

    {1, salida, errores} = correr([copybook])
    assert salida =~ "nombre: :b"
    assert errores =~ "línea 2"
    assert errores =~ "COMP no tiene equivalente"
  end

  test "lo que no se puede importar es el código 2" do
    assert {2, "", errores} = correr(["no_existe.cpy"])
    assert errores =~ "no se pudo leer"

    assert {2, "", errores} = correr([ruta("movimiento.cpy"), "--registro", "OTRO"])
    assert errores =~ "no se pudo importar"

    assert {2, "", errores} = correr([ruta("movimiento.cpy"), "--formato", "xml"])
    assert errores =~ "--formato es exs o json"

    assert {2, "", errores} = correr([ruta("movimiento.cpy"), "--encoding", "ebcdic"])
    assert errores =~ "--encoding es uno de"

    assert {2, "", errores} = correr([])
    assert errores =~ "falta la ruta"

    assert {2, "", errores} = correr(["a", "b"])
    assert errores =~ "sobran argumentos"

    assert {2, "", errores} = correr(["--nada"])
    assert errores =~ "opciones inválidas"
  end
end
