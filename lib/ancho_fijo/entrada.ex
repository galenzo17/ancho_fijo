defmodule AnchoFijo.Entrada do
  @moduledoc false
  # Resuelve el argumento `entrada` que comparten `detectar/2`, `parsear/3` y
  # `stream/3`: puede ser el contenido del archivo, una ruta, o un enumerable de
  # líneas ya abierto por el llamador.

  alias AnchoFijo.Diagnostico

  @limite_ruta 4095
  @muestra_default 64_000
  @bloque 65_536

  @spec leer(term(), keyword()) :: {:ok, binary()} | {:error, [Diagnostico.t()]}
  def leer(entrada, opts \\ [])

  def leer(entrada, opts) when is_binary(entrada) do
    if ruta?(entrada, opts), do: leer_archivo(entrada, opts), else: {:ok, entrada}
  end

  def leer(entrada, _opts), do: {:error, [no_es_entrada(entrada)]}

  @doc false
  @spec leer_muestra(term(), keyword()) :: {:ok, binary(), boolean()} | {:error, [Diagnostico.t()]}
  def leer_muestra(entrada, opts \\ [])

  def leer_muestra(entrada, opts) when is_binary(entrada) do
    limite = Keyword.get(opts, :bytes, @muestra_default)

    if ruta?(entrada, opts) do
      leer_muestra_de_archivo(entrada, limite, opts)
    else
      {:ok, recortar(entrada, limite), byte_size(entrada) > limite}
    end
  end

  def leer_muestra(entrada, _opts), do: {:error, [no_es_entrada(entrada)]}

  @spec lineas(term(), keyword()) :: {:ok, Enumerable.t()} | {:error, [Diagnostico.t()]}
  def lineas(entrada, opts \\ [])

  def lineas(entrada, opts) when is_binary(entrada) do
    if ruta?(entrada, opts) do
      abrir_stream(entrada, opts)
    else
      {:ok, dividir(entrada)}
    end
  end

  def lineas(entrada, _opts) do
    if enumerable?(entrada), do: {:ok, entrada}, else: {:error, [no_es_entrada(entrada)]}
  end

  # Si la entrada se va a tratar como ruta, con la misma regla que `leer/2`.
  @doc false
  @spec es_ruta?(term(), keyword()) :: boolean()
  def es_ruta?(entrada, opts) when is_binary(entrada), do: ruta?(entrada, opts)
  def es_ruta?(_entrada, _opts), do: false

  # De dónde viene la entrada, para la metadata de telemetría: `:archivo`,
  # `:contenido` o `:enumerable`. No lee nada.
  @doc false
  @spec origen(term(), keyword()) :: :archivo | :contenido | :enumerable | :otro
  def origen(entrada, opts) when is_binary(entrada) do
    if ruta?(entrada, opts), do: :archivo, else: :contenido
  end

  def origen(entrada, _opts) do
    if enumerable?(entrada), do: :enumerable, else: :otro
  end

  @spec dividir(binary()) :: [binary()]
  def dividir(binario), do: String.split(binario, ["\r\n", "\n", "\r"])

  # Las mismas piezas que `dividir/1`, pero de a una: `parsear/3` en modo
  # estricto corta en la primera línea mala, y partir y numerar dos millones
  # de líneas para mirar mil es lo que lo hacía ocupar cuatro veces el
  # archivo. Cada pieza es un sub-binario del original, sin copia.
  @spec dividir_lazy(binary()) :: Enumerable.t()
  def dividir_lazy(binario), do: binario |> dividir_lazy_con_offset() |> Stream.map(&elem(&1, 0))

  # Las mismas piezas, cada una con el offset en bytes donde empieza: es lo
  # que una traza necesita, y sale del mismo recorrido sin partir nada de
  # más. La pieza final después del último terminador es `""`, como en
  # `dividir/1`.
  @spec dividir_lazy_con_offset(binary()) :: Enumerable.t()
  def dividir_lazy_con_offset(binario) do
    patron = :binary.compile_pattern(["\r\n", "\n", "\r"])
    tamano = byte_size(binario)

    Stream.unfold(0, fn
      nil ->
        nil

      desde ->
        case :binary.match(binario, patron, scope: {desde, tamano - desde}) do
          {hasta, largo} -> {{binary_part(binario, desde, hasta - desde), desde}, hasta + largo}
          :nomatch -> {{binary_part(binario, desde, tamano - desde), desde}, nil}
        end
    end)
  end

  # Como `dividir/1`, pero cada línea conserva su terminador, que es lo que
  # hace falta para saber en qué byte empieza la siguiente. Es lo mismo que
  # entrega `File.stream!/1`, así que `stream/3` trata igual a los dos.
  @spec dividir_con_terminador(binary()) :: [binary()]
  def dividir_con_terminador(binario) do
    ~r/\r\n|\n|\r/
    |> Regex.split(binario, include_captures: true)
    |> Enum.chunk_every(2)
    |> Enum.map(&IO.iodata_to_binary/1)
  end

  @spec sin_terminador(binary()) :: binary()
  def sin_terminador(linea), do: linea |> recortar_final(?\n) |> recortar_final(?\r)

  # Cada `\n` del final y después cada `\r`, byte a byte: lo mismo que
  # hacía `String.trim_trailing/2` dos veces, sin buscar patrones.
  defp recortar_final(binario, byte) do
    tamano = byte_size(binario)

    if tamano > 0 and :binary.at(binario, tamano - 1) == byte,
      do: recortar_final(binary_part(binario, 0, tamano - 1), byte),
      else: binario
  end

  defp abrir_stream(ruta, opts) do
    if File.regular?(ruta) do
      {:ok, File.stream!(ruta)}
    else
      {:error, [ilegible(ruta, :enoent, opts)]}
    end
  end

  # Las líneas con su terminador, byte a byte como están en el archivo. Para
  # un binario es `dividir_con_terminador/1`; para una ruta, bloques crudos
  # partidos acá, porque `File.stream!/1` en modo línea convierte CRLF en LF
  # y no corta por CR solo. Un enumerable del llamador se entrega como viene.
  @doc false
  @spec lineas_con_terminador(term(), keyword()) ::
          {:ok, Enumerable.t()} | {:error, [Diagnostico.t()]}
  def lineas_con_terminador(entrada, opts) when is_binary(entrada) do
    if ruta?(entrada, opts) do
      with {:ok, bloques} <- bloques(entrada, opts), do: {:ok, partir_bloques(bloques)}
    else
      {:ok, dividir_con_terminador(entrada)}
    end
  end

  def lineas_con_terminador(entrada, opts), do: lineas(entrada, opts)

  # El contenido en bloques de bytes: uno solo para un binario, los del
  # archivo para una ruta, los que vengan para un enumerable.
  @doc false
  @spec bloques(term(), keyword()) :: {:ok, Enumerable.t()} | {:error, [Diagnostico.t()]}
  def bloques(entrada, opts) when is_binary(entrada) do
    cond do
      not ruta?(entrada, opts) -> {:ok, [entrada]}
      File.regular?(entrada) -> {:ok, stream_de_bloques(entrada)}
      true -> {:error, [ilegible(entrada, :enoent, opts)]}
    end
  end

  def bloques(entrada, opts), do: lineas(entrada, opts)

  # `File.stream!/3` cambió el orden de sus argumentos en Elixir 1.16 y el
  # orden viejo se deprecó; un `Stream.resource/3` sobre `IO.binread/2` es
  # igual de lazy y compila sin avisos en toda la matriz.
  defp stream_de_bloques(ruta) do
    Stream.resource(
      fn -> File.open!(ruta, [:read, :binary, :raw]) end,
      fn dispositivo ->
        case IO.binread(dispositivo, @bloque) do
          datos when is_binary(datos) -> {[datos], dispositivo}
          _eof_o_error -> {:halt, dispositivo}
        end
      end,
      fn dispositivo -> File.close(dispositivo) end
    )
  end

  # Parte un stream de bloques en líneas con terminador, arrastrando el
  # pedazo incompleto de un bloque al siguiente. Un bloque que termina en CR
  # se guarda entero porque puede ser la mitad de un CRLF.
  defp partir_bloques(bloques) do
    Stream.transform(
      bloques,
      fn -> "" end,
      fn bloque, resto -> partir_completas(resto <> bloque) end,
      fn resto -> if resto == "", do: {[], ""}, else: {[resto], ""} end,
      fn _resto -> :ok end
    )
  end

  defp partir_completas(""), do: {[], ""}

  defp partir_completas(datos) do
    {completas, [ultima]} = datos |> dividir_con_terminador() |> Enum.split(-1)

    cond do
      String.ends_with?(ultima, "\r") -> {completas, ultima}
      String.ends_with?(ultima, "\n") -> {completas ++ [ultima], ""}
      true -> {completas, ultima}
    end
  end

  @bom_utf8 <<0xEF, 0xBB, 0xBF>>

  # Registros de largo fijo uno tras otro, sin terminador (`RECFM=F`): cada
  # `largo` bytes es un registro, sin mirar qué bytes son. Un `\r` o un `\n`
  # dentro de un registro es un dato (un COMP-3 puede traer 0x0D), así que
  # acá no se busca ningún terminador. Lo que se corta son bloques: uno para
  # un binario, los del archivo para una ruta, los del enumerable del
  # llamador; un registro puede quedar partido entre dos y se arrastra.
  #
  # Dos excepciones, las dos en los extremos. Un BOM UTF-8 al principio va
  # pegado al primer registro, que mide `largo + 3`: así `bom: :ignorar` lo
  # saca como en un archivo con terminadores, y con `:rechazar` el
  # diagnóstico de largo de la línea 1 lo nombra, en vez de correr todos los
  # registros tres bytes. Y un resto final hecho solo de `\r` y `\n` (el
  # salto que deja un editor o una transferencia en modo texto) sale como
  # `""`, que `omitir_vacias` descarta; cualquier otro resto corto sale tal
  # cual y es un diagnóstico de largo. Cada registro es un sub-binario del
  # bloque, sin copia, y se entrega de a uno.
  @doc false
  @spec cortar_registros(Enumerable.t(), pos_integer()) :: Enumerable.t()
  def cortar_registros(bloques, largo) when is_integer(largo) and largo > 0 do
    Stream.transform(
      bloques,
      fn -> {:inicio, ""} end,
      fn
        bloque, {fase, ""} when is_binary(bloque) -> cortar_fijos(fase, bloque, largo)
        bloque, {fase, resto} when is_binary(bloque) -> cortar_fijos(fase, resto <> bloque, largo)
        otro, acumulado -> {[otro], acumulado}
      end,
      fn {fase, resto} -> {al_final(fase, resto, largo), {:resto, ""}} end,
      fn _acumulado -> :ok end
    )
  end

  # Al principio hay que ver tres bytes para saber si hay BOM, y con BOM,
  # tener el primer registro entero.
  defp cortar_fijos(:inicio, datos, _largo) when byte_size(datos) < 3, do: {[], {:inicio, datos}}

  defp cortar_fijos(:inicio, @bom_utf8 <> _ = datos, largo) do
    if byte_size(datos) >= largo + 3 do
      primero = binary_part(datos, 0, largo + 3)
      resto = binary_part(datos, largo + 3, byte_size(datos) - largo - 3)
      {siguientes, acumulado} = cortar_fijos(:resto, resto, largo)
      {Stream.concat([primero], siguientes), acumulado}
    else
      {[], {:inicio, datos}}
    end
  end

  defp cortar_fijos(_fase, datos, largo) do
    completos = div(byte_size(datos), largo)
    resto = binary_part(datos, completos * largo, byte_size(datos) - completos * largo)

    registros =
      if completos == 0,
        do: [],
        else: Stream.map(0..(completos - 1), &binary_part(datos, &1 * largo, largo))

    {registros, {:resto, resto}}
  end

  # Lo que quedó al terminar. Si todavía se esperaban los tres bytes del
  # BOM, puede haber registros enteros sin cortar: un archivo de dos
  # registros de un byte no llega nunca a tres. Un BOM con menos de un
  # registro detrás sale entero, para que el diagnóstico de la línea 1 lo
  # nombre.
  defp al_final(:inicio, @bom_utf8 <> _ = resto, _largo), do: [resto]

  defp al_final(_fase, resto, largo) do
    {registros, {:resto, cola}} = cortar_fijos(:resto, resto, largo)
    Stream.concat(registros, resto_final(cola))
  end

  defp resto_final(""), do: []

  defp resto_final(resto) do
    if String.replace(resto, ["\r", "\n"], "") == "", do: [""], else: [resto]
  end

  defp leer_archivo(ruta, opts) do
    case File.read(ruta) do
      {:ok, contenido} -> {:ok, contenido}
      {:error, motivo} -> {:error, [ilegible(ruta, motivo, opts)]}
    end
  end

  defp leer_muestra_de_archivo(ruta, limite, opts) do
    case File.open(ruta, [:read, :binary]) do
      {:ok, dispositivo} -> leer_bytes(dispositivo, ruta, limite, opts)
      {:error, motivo} -> {:error, [ilegible(ruta, motivo, opts)]}
    end
  end

  defp leer_bytes(dispositivo, ruta, limite, opts) do
    resultado = IO.binread(dispositivo, limite + 1)
    :ok = File.close(dispositivo)

    case resultado do
      :eof -> {:ok, "", false}
      {:error, motivo} -> {:error, [ilegible(ruta, motivo, opts)]}
      datos -> {:ok, recortar(datos, limite), byte_size(datos) > limite}
    end
  end

  defp recortar(binario, limite) when byte_size(binario) <= limite, do: binario
  defp recortar(binario, limite), do: :binary.part(binario, 0, limite)

  defp ruta?(binario, opts) do
    case Keyword.get(opts, :desde, :auto) do
      :archivo -> true
      :contenido -> false
      :auto -> plausible_como_ruta?(binario) and (regular?(binario) or parece_ruta?(binario))
    end
  end

  # Una muestra de archivo y una ruta son ambas binarios, así que hay que
  # decidir. Un nombre de archivo no trae saltos de línea ni bytes nulos y no
  # mide más que el límite del sistema; ante la duda, `desde:` lo zanja.
  defp plausible_como_ruta?(binario) do
    byte_size(binario) in 1..@limite_ruta and
      not String.contains?(binario, ["\n", "\r", <<0>>])
  end

  # Un binario que parece una ruta y no existe es una ruta que no existe, no
  # el contenido de un archivo de una línea: el diagnóstico tiene que decir
  # "no existe", no "la línea mide 16 bytes". Parece una ruta si termina en
  # una extensión (una letra y hasta cuatro alfanuméricos: `.txt`, `.dat`;
  # `"TOTAL 12.50"` no) o empieza como una (`/`, `./`, `../`, `~/`, `C:\`,
  # `\\`). Un `/` en el medio no alcanza: `"01/01/1950"` es una fecha.
  @extension ~r/\.[A-Za-z][A-Za-z0-9]{0,4}\z/
  @prefijos_de_ruta ["/", "./", "../", "~/", "\\\\"]

  defp parece_ruta?(binario) do
    Regex.match?(@extension, binario) or String.starts_with?(binario, @prefijos_de_ruta) or
      Regex.match?(~r/\A[A-Za-z]:[\\\/]/, binario)
  end

  defp regular?(binario) do
    File.regular?(binario)
  rescue
    ArgumentError -> false
  end

  defp enumerable?(entrada) do
    Enumerable.impl_for(entrada) != nil
  end

  defp ilegible(ruta, motivo, opts) do
    Diagnostico.nuevo(
      tipo: :entrada,
      esperado: "un archivo legible en #{inspect(ruta)}",
      recibido: inspect(motivo),
      causa_probable: descripcion_motivo(motivo) <> pista_de_desde(motivo, opts)
    )
  end

  # Sin `desde:`, la entrada se tomó por ruta porque lo parecía; si era el
  # contenido, la opción lo zanja.
  defp pista_de_desde(:enoent, opts) do
    if Keyword.get(opts, :desde, :auto) == :auto,
      do: "; si quiso pasar el contenido y no una ruta, declare desde: :contenido",
      else: ""
  end

  defp pista_de_desde(_motivo, _opts), do: ""

  defp descripcion_motivo(:enoent), do: "la ruta no existe; revise el directorio de trabajo"
  defp descripcion_motivo(:eacces), do: "el proceso no tiene permisos de lectura sobre el archivo"
  defp descripcion_motivo(:eisdir), do: "la ruta es un directorio, no un archivo"
  defp descripcion_motivo(motivo), do: "error del sistema de archivos: #{inspect(motivo)}"

  # El término no se inspecciona entero: una lista de líneas o un mapa con
  # datos terminarían en el mensaje, y el mensaje termina en el log.
  @doc false
  @spec describir(term()) :: String.t()
  def describir(termino) when is_integer(termino), do: "un entero"
  def describir(termino) when is_float(termino), do: "un float"
  def describir(nil), do: "nil"
  def describir(termino) when is_boolean(termino), do: "un booleano"
  def describir(termino) when is_atom(termino), do: "un átomo"
  def describir(termino) when is_binary(termino), do: "un binario de #{byte_size(termino)} bytes"
  def describir(termino) when is_list(termino), do: "una lista de #{length(termino)} elementos"
  def describir(termino) when is_struct(termino), do: "un %#{inspect(termino.__struct__)}{}"
  def describir(termino) when is_map(termino), do: "un mapa de #{map_size(termino)} claves"
  def describir(termino) when is_tuple(termino), do: "una tupla de #{tuple_size(termino)}"
  def describir(termino) when is_function(termino), do: "una función"
  def describir(_termino), do: "un término de otro tipo"

  defp no_es_entrada(entrada) do
    Diagnostico.nuevo(
      tipo: :entrada,
      esperado: "un binario con el contenido, una ruta a un archivo o un enumerable de líneas",
      recibido: describir(entrada),
      causa_probable: "el argumento de entrada no es de un tipo que se pueda leer"
    )
  end
end
