defmodule AnchoFijo.Copybook do
  @moduledoc """
  Traduce un copybook de COBOL a la definición de un `AnchoFijo.Layout`: la
  keyword list que recibe `Layout.nuevo/1`. `mix ancho_fijo.importar` es esto
  desde la terminal, en Elixir o en JSON.

      iex> copybook = \"\"\"
      ...>        01  MOVIMIENTO.
      ...>            05  CUENTA        PIC X(10).
      ...>            05  IMPORTE       PIC S9(9)V99 COMP-3.
      ...>            05  CUOTAS        PIC S9(3).
      ...>            05  ESTADO        PIC X.
      ...>                88  PAGADO    VALUE 'P'.
      ...>                88  PENDIENTE VALUE 'X'.
      ...>            05  FILLER        PIC X(4).
      ...> \"\"\"
      iex> {:ok, definicion, []} = AnchoFijo.Copybook.importar(copybook)
      iex> definicion[:campos]
      [
        [nombre: :cuenta, largo: 10, descripcion: "CUENTA PIC X(10)"],
        [nombre: :importe, largo: 6, tipo: :empaquetado, precision: 2, descripcion: "IMPORTE PIC S9(9)V99 COMP-3"],
        [nombre: :cuotas, largo: 3, tipo: :entero, signo: :sobreimpreso, descripcion: "CUOTAS PIC S9(3)"],
        [nombre: :estado, largo: 1, en: ["P", "X"], descripcion: "ESTADO PIC X; 88 PAGADO 'P', 88 PENDIENTE 'X'"],
        [nombre: :filler, largo: 4, tipo: :relleno]
      ]
      iex> definicion[:encoding]
      :cp037

  ## La traducción

  | COBOL | layout |
  | --- | --- |
  | `PIC X(n)`, `PIC A(n)` | `:texto` de largo `n` |
  | `PIC 9(n)` | `:entero` |
  | `PIC 9(n)V9(d)` | `:decimal` con `precision: d` (decimales implícitos) |
  | `PIC S9(n)` | `signo: :sobreimpreso`, el default de COBOL |
  | `SIGN LEADING SEPARATE`, `SIGN TRAILING SEPARATE` | `signo: :inicial`, `signo: :final`, con una posición más |
  | `COMP-3`, `PACKED-DECIMAL` | `:empaquetado`; sin `S`, `sin_signo: true` |
  | `OCCURS n` | `:grupo` con `repetir: n` (un campo elemental, dentro de un grupo de un campo) |
  | un grupo sin `OCCURS` | sus campos, en el lugar del grupo |
  | `FILLER`, o un campo sin nombre | `:relleno` |
  | niveles 88 con valores simples | `en:` con esos valores, y los nombres en `:descripcion` |

  Cada campo trae en `:descripcion` su declaración original, que es lo que
  `documentar/2` muestra. Con más de un nivel 01, se importa el primero, o
  el que nombre `registro:`.

  Lo que no tiene equivalente no se ignora: es una advertencia con la línea
  del copybook. Un `COMP`/`BINARY`, un `COMP-1`/`COMP-2` o un `POINTER` se
  importa como `:relleno` de su largo en bytes, para que el resto de las
  posiciones no se corra. `OCCURS DEPENDING ON` se importa con el máximo; un
  `REDEFINES` deja la primera definición, porque una `:variante` necesita el
  campo que elige la forma y el copybook no lo dice; un `PIC` editado
  (`ZZ9.99`) es `:texto`. `SYNC` no agrega los bytes de alineación.

  ## Opciones

    * `:registro` — el nombre del nivel 01 a importar, como está en el
      copybook. Default: el primero.
    * `:encoding` — el del layout. Default `:cp037`: un copybook describe un
      archivo de mainframe, y si trae empaquetados no se pudo convertir.
      Para un archivo ya convertido, `:latin1` u otro.

  El formato de la fuente se reconoce solo: el fijo de COBOL (columnas 1 a
  6 de secuencia, la 7 de indicador, el código en la 8 a la 72) o libre.
  """

  alias AnchoFijo.Diagnostico
  alias AnchoFijo.Layout
  alias AnchoFijo.Transcodificacion

  @type resultado ::
          {:ok, keyword(), [Diagnostico.t()]} | {:error, [Diagnostico.t()]}

  @empaquetados ~w(COMP-3 COMPUTATIONAL-3 PACKED-DECIMAL)
  @binarios ~w(COMP COMP-4 COMP-5 COMPUTATIONAL COMPUTATIONAL-4 COMPUTATIONAL-5 BINARY)
  @usos @empaquetados ++
          @binarios ++
          ~w(DISPLAY COMP-1 COMP-2 COMPUTATIONAL-1 COMPUTATIONAL-2 POINTER INDEX NATIONAL)
  @figurativas ~w(ZERO ZEROS ZEROES SPACE SPACES HIGH-VALUE HIGH-VALUES LOW-VALUE LOW-VALUES QUOTE QUOTES)
  @directivas ~w(EJECT SKIP1 SKIP2 SKIP3)

  @doc """
  Traduce el texto de un copybook. Devuelve la definición del layout, ya
  validada con `Layout.nuevo/1`, y las advertencias de lo que no tiene
  equivalente; o los errores de un copybook que no se puede leer.
  """
  @spec importar(String.t(), keyword()) :: resultado()
  def importar(fuente, opts \\ []) when is_binary(fuente) and is_list(opts) do
    encoding = Keyword.get(opts, :encoding, :cp037)

    unless encoding in Transcodificacion.encodings() do
      raise ArgumentError,
            "AnchoFijo.Copybook.importar/2: :encoding en #{inspect(Transcodificacion.encodings())}, " <>
              "llegó #{inspect(encoding)}"
    end

    with {:ok, entradas, avisos} <- entradas(fuente),
         {:ok, registro, avisos_registro} <- elegir_registro(arbol(entradas), opts[:registro]) do
      {campos, avisos_campos} = campos_de(registro.hijos, %{uso: nil, signo: nil})
      {campos, avisos_nombres} = nombres_unicos(campos)

      definicion = [nombre: registro.nombre, encoding: encoding, campos: campos]
      avisos = avisos ++ avisos_registro ++ avisos_campos ++ avisos_nombres

      case Layout.nuevo(definicion) do
        {:ok, _layout} -> {:ok, definicion, avisos}
        {:error, diagnosticos} -> {:error, diagnosticos}
      end
    end
  end

  # ------------------------------------------------------------ la fuente

  # Las líneas de código, sin comentarios ni área de secuencia, como
  # `{numero, texto}`.
  defp lineas(fuente) do
    numeradas =
      fuente
      |> String.split(["\r\n", "\n"])
      |> Enum.with_index(1)
      |> Enum.reject(fn {linea, _n} -> String.trim(linea) == "" end)

    fijo? = numeradas != [] and Enum.all?(numeradas, fn {linea, _n} -> formato_fijo?(linea) end)

    Enum.flat_map(numeradas, fn {linea, numero} ->
      case codigo(linea, fijo?) do
        nil -> []
        texto -> [{numero, sin_comentario_final(texto)}]
      end
    end)
  end

  # Fijo: la secuencia es seis dígitos o seis espacios, y la columna 7 es un
  # indicador. Una línea libre con sangría ("    05 X") no lo cumple.
  defp formato_fijo?(linea) do
    secuencia = String.slice(linea, 0, 6)

    String.length(linea) >= 7 and
      (secuencia =~ ~r/^\d{6}$/ or secuencia == "      ") and
      String.at(linea, 6) in [" ", "*", "/", "-", "D", "d"]
  end

  defp codigo(linea, true = _fijo) do
    case String.at(linea, 6) do
      indicador when indicador in ["*", "/", "D", "d"] -> nil
      _codigo -> String.slice(linea, 7, 65)
    end
  end

  defp codigo(linea, false) do
    if String.starts_with?(String.trim_leading(linea), "*"), do: nil, else: linea
  end

  defp sin_comentario_final(texto) do
    case :binary.match(texto, "*>") do
      {inicio, _} -> binary_part(texto, 0, inicio)
      :nomatch -> texto
    end
  end

  # Las sentencias: los tokens hasta un punto seguido de espacio o fin de
  # línea. Un punto dentro de un PIC (`9.99`) es parte del token.
  defp entradas(fuente) do
    tokens =
      Enum.flat_map(lineas(fuente), fn {numero, texto} ->
        ~r/"(?:[^"]|"")*"|'(?:[^']|'')*'|[^\s"']+/
        |> Regex.scan(texto)
        |> Enum.flat_map(fn [token] -> separar_punto(token) end)
        |> Enum.reject(&(&1 in @directivas))
        |> Enum.map(&{&1, numero})
      end)

    {sentencias, pendiente} =
      Enum.reduce(tokens, {[], []}, fn
        {:fin, _n}, {sentencias, []} -> {sentencias, []}
        {:fin, _n}, {sentencias, actual} -> {[Enum.reverse(actual) | sentencias], []}
        token, {sentencias, actual} -> {sentencias, [token | actual]}
      end)

    sentencias = Enum.reverse(sentencias)

    avisos =
      case pendiente do
        [] ->
          []

        actual ->
          [
            aviso(
              elem(List.last(actual), 1),
              nil,
              "la última sentencia no termina en punto",
              "se leyó igual"
            )
          ]
      end

    sentencias = if pendiente == [], do: sentencias, else: sentencias ++ [Enum.reverse(pendiente)]
    entradas_de(sentencias, avisos)
  end

  defp separar_punto(token) do
    cond do
      String.starts_with?(token, ["'", "\""]) -> [token]
      token == "." -> [:fin]
      String.ends_with?(token, ".") -> [String.trim_trailing(token, "."), :fin]
      String.ends_with?(token, [",", ";"]) -> [String.slice(token, 0..-2//1)]
      true -> [token]
    end
  end

  defp entradas_de(sentencias, avisos) do
    {entradas, avisos, errores} =
      Enum.reduce(sentencias, {[], avisos, []}, &acumular_entrada/2)

    cond do
      errores != [] -> {:error, Enum.reverse(errores)}
      entradas == [] -> {:error, [sin_registro()]}
      true -> {:ok, Enum.reverse(entradas), avisos}
    end
  end

  defp acumular_entrada([{primero, linea} | _] = sentencia, {entradas, avisos, errores}) do
    if primero =~ ~r/^\d{1,2}$/,
      do: con_entrada(entrada(sentencia), {entradas, avisos, errores}),
      else: {entradas, avisos ++ [no_es_entrada(linea, primero)], errores}
  end

  defp con_entrada({:ok, entrada, nuevos}, {entradas, avisos, errores}),
    do: {[entrada | entradas], avisos ++ nuevos, errores}

  defp con_entrada({:error, diagnostico}, {entradas, avisos, errores}),
    do: {entradas, avisos, [diagnostico | errores]}

  defp no_es_entrada(linea, primero) do
    aviso(
      linea,
      nil,
      "una sentencia que no empieza con un número de nivel: #{primero}",
      "se omitió; un COPY o un REPLACE se resuelven antes de importar"
    )
  end

  # ------------------------------------------------------------ una entrada

  defp entrada([{nivel, linea} | resto]) do
    nivel = String.to_integer(nivel)
    tokens = Enum.map(resto, &elem(&1, 0))

    {nombre, clausulas} =
      case tokens do
        [primero | siguientes] ->
          if clausula?(primero), do: {"FILLER", tokens}, else: {primero, siguientes}

        [] ->
          {"FILLER", []}
      end

    base = %{
      nivel: nivel,
      linea: linea,
      nombre: String.upcase(nombre),
      pic: nil,
      uso: nil,
      occurs: nil,
      depending: nil,
      redefines: nil,
      valores: [],
      signo: nil,
      sync: false,
      justificado: false,
      blank_when_zero: false,
      renames: false,
      hijos: [],
      condiciones: []
    }

    case clausulas(Enum.map(clausulas, &String.upcase/1), clausulas, base, []) do
      {:ok, entrada, avisos} -> {:ok, entrada, avisos}
      {:error, causa} -> {:error, error(linea, nombre, causa)}
    end
  end

  defp clausula?(token) do
    String.upcase(token) in (~w(PIC PICTURE USAGE OCCURS REDEFINES VALUE VALUES SIGN LEADING TRAILING
                                JUSTIFIED JUST BLANK SYNC SYNCHRONIZED RENAMES GLOBAL EXTERNAL) ++
                               @usos)
  end

  # `mayusculas` y `originales` van juntos: los literales conservan su caja.
  defp clausulas([], [], entrada, avisos), do: {:ok, entrada, avisos}

  defp clausulas([p | m], [_ | o], entrada, avisos) when p in ["PIC", "PICTURE"] do
    {m, o} = opcional(m, o, "IS")

    case o do
      [pic | o2] -> clausulas(tl(m), o2, %{entrada | pic: String.upcase(pic)}, avisos)
      [] -> {:error, "PIC sin la cadena del picture"}
    end
  end

  defp clausulas(["USAGE" | m], [_ | o], entrada, avisos) do
    {m, o} = opcional(m, o, "IS")

    case m do
      [uso | m2] -> clausulas(m2, tl(o), %{entrada | uso: uso}, avisos)
      [] -> {:error, "USAGE sin el uso"}
    end
  end

  defp clausulas([uso | m], [_ | o], entrada, avisos) when uso in @usos,
    do: clausulas(m, o, %{entrada | uso: uso}, avisos)

  defp clausulas(["OCCURS" | m], [_ | o], entrada, avisos), do: occurs(m, o, entrada, avisos)

  defp clausulas(["REDEFINES", redefinido | m], [_, _ | o], entrada, avisos),
    do: clausulas(m, o, %{entrada | redefines: redefinido}, avisos)

  defp clausulas([v | m], [_ | o], entrada, avisos) when v in ["VALUE", "VALUES"] do
    {m, o} = opcional(m, o, "IS")
    {m, o} = opcional(m, o, "ARE")
    {valores, m, o} = literales(m, o, [])
    clausulas(m, o, %{entrada | valores: valores}, avisos)
  end

  defp clausulas(["SIGN" | m], [_ | o], entrada, avisos) do
    {m, o} = opcional(m, o, "IS")
    clausulas(m, o, entrada, avisos)
  end

  defp clausulas([lado | m], [_ | o], entrada, avisos) when lado in ["LEADING", "TRAILING"] do
    {separado?, m, o} =
      case m do
        ["SEPARATE", "CHARACTER" | m2] -> {true, m2, Enum.drop(o, 2)}
        ["SEPARATE" | m2] -> {true, m2, tl(o)}
        _ -> {false, m, o}
      end

    clausulas(m, o, %{entrada | signo: {lado, separado?}}, avisos)
  end

  defp clausulas([j | m], [_ | o], entrada, avisos) when j in ["JUSTIFIED", "JUST"] do
    {m, o} = opcional(m, o, "RIGHT")
    clausulas(m, o, %{entrada | justificado: true}, avisos)
  end

  defp clausulas(["BLANK" | m], [_ | o], entrada, avisos) do
    {m, o} = opcional(m, o, "WHEN")
    {m, o} = Enum.reduce(~w(ZERO ZEROS ZEROES), {m, o}, fn z, {m, o} -> opcional(m, o, z) end)
    clausulas(m, o, %{entrada | blank_when_zero: true}, avisos)
  end

  defp clausulas([s | m], [_ | o], entrada, avisos) when s in ["SYNC", "SYNCHRONIZED"] do
    {m, o} = opcional(m, o, "LEFT")
    {m, o} = opcional(m, o, "RIGHT")
    clausulas(m, o, %{entrada | sync: true}, avisos)
  end

  defp clausulas(["RENAMES" | _], _o, entrada, avisos),
    do: {:ok, %{entrada | renames: true}, avisos}

  defp clausulas([g | m], [_ | o], entrada, avisos) when g in ["GLOBAL", "EXTERNAL", "IS"],
    do: clausulas(m, o, entrada, avisos)

  defp clausulas([otra | m], [_ | o], entrada, avisos) do
    aviso =
      aviso(entrada.linea, entrada.nombre, "la cláusula #{otra}", "no se reconoce y se omitió")

    clausulas(m, o, entrada, avisos ++ [aviso])
  end

  defp opcional([palabra | m], [_ | o], palabra), do: {m, o}
  defp opcional(m, o, _palabra), do: {m, o}

  defp occurs(m, o, entrada, avisos) do
    with [n | m] <- m,
         {veces, ""} <- Integer.parse(n) do
      o = tl(o)

      {maximo, m, o} =
        case m do
          ["TO", hasta | m2] -> {String.to_integer(hasta), m2, Enum.drop(o, 2)}
          _ -> {veces, m, o}
        end

      {m, o} = opcional(m, o, "TIMES")
      {depending, m, o} = depending(m, o)
      {m, o} = claves_e_indices(m, o)
      clausulas(m, o, %{entrada | occurs: maximo, depending: depending}, avisos)
    else
      _ -> {:error, "OCCURS sin la cantidad de repeticiones"}
    end
  end

  defp depending(["DEPENDING", "ON", campo | m], [_, _, _ | o]), do: {campo, m, o}
  defp depending(["DEPENDING", campo | m], [_, _ | o]), do: {campo, m, o}
  defp depending(m, o), do: {nil, m, o}

  # ASCENDING KEY IS a b, INDEXED BY i j: nombres para el programa, no
  # posiciones del registro.
  defp claves_e_indices([k | m], [_ | o]) when k in ["ASCENDING", "DESCENDING", "INDEXED"] do
    {m, o} = Enum.reduce(~w(KEY IS BY), {m, o}, fn p, {m, o} -> opcional(m, o, p) end)
    {m, o} = saltar_nombres(m, o)
    claves_e_indices(m, o)
  end

  defp claves_e_indices(m, o), do: {m, o}

  defp saltar_nombres([n | m] = todos, [_ | o] = originales) do
    if clausula?(n) or n in ["ASCENDING", "DESCENDING", "INDEXED"],
      do: {todos, originales},
      else: saltar_nombres(m, o)
  end

  defp saltar_nombres([], []), do: {[], []}

  # Los valores de un VALUE: literales, figurativas y rangos con THRU.
  defp literales([t | m], [original | o], acumulados) when t in ["THRU", "THROUGH"] do
    [desde | resto] = acumulados

    case {m, o} do
      {[_ | m2], [hasta | o2]} -> literales(m2, o2, [{:rango, desde, literal(hasta)} | resto])
      _ -> {Enum.reverse(acumulados), [t | m], [original | o]}
    end
  end

  defp literales(["ALL" | m], [_ | o], acumulados), do: literales(m, o, acumulados)

  defp literales([t | m], [original | o], acumulados) do
    if literal?(t, original),
      do: literales(m, o, [literal(original) | acumulados]),
      else: {Enum.reverse(acumulados), [t | m], [original | o]}
  end

  defp literales([], [], acumulados), do: {Enum.reverse(acumulados), [], []}

  defp literal?(t, original),
    do: t in @figurativas or String.starts_with?(original, ["'", "\""]) or t =~ ~r/^[+-]?\d*\.?\d+$/

  defp literal("'" <> _ = texto),
    do: {:texto, texto |> String.slice(1..-2//1) |> String.replace("''", "'")}

  defp literal("\"" <> _ = texto),
    do: {:texto, texto |> String.slice(1..-2//1) |> String.replace("\"\"", "\"")}

  defp literal(token) do
    mayusculas = String.upcase(token)
    if mayusculas in @figurativas, do: {:figurativa, mayusculas}, else: {:numero, token}
  end

  # ------------------------------------------------------------ el árbol

  # Los 88 van a la entrada anterior; el resto anida por número de nivel.
  defp arbol(entradas) do
    {raices, pila} =
      Enum.reduce(entradas, {[], []}, fn entrada, {raices, pila} ->
        if entrada.nivel == 88,
          do: {raices, condicion(pila, entrada)},
          else: apilar(raices, pila, entrada)
      end)

    {raices, []} = cerrar(raices, pila, 0)
    Enum.reverse(raices)
  end

  defp condicion([actual | pila], entrada),
    do: [%{actual | condiciones: actual.condiciones ++ [entrada]} | pila]

  defp condicion([], _entrada), do: []

  # Un 66 (RENAMES) es del registro, no del campo anterior.
  defp apilar(raices, pila, entrada) do
    {raices, pila} = cerrar(raices, pila, if(entrada.nivel == 66, do: 2, else: entrada.nivel))
    {raices, [entrada | pila]}
  end

  # Cierra las entradas de la pila de nivel >= `nivel`, colgándolas de su
  # padre o, sin padre, como raíces.
  defp cerrar(raices, [actual | resto], nivel) when actual.nivel >= nivel do
    actual = %{actual | hijos: Enum.reverse(actual.hijos)}

    case resto do
      [padre | pila] -> cerrar(raices, [%{padre | hijos: [actual | padre.hijos]} | pila], nivel)
      [] -> cerrar([actual | raices], [], nivel)
    end
  end

  defp cerrar(raices, pila, _nivel), do: {raices, pila}

  defp elegir_registro(raices, nil) do
    [primero | otros] = raices

    avisos =
      Enum.map(otros, fn otro ->
        aviso(
          otro.linea,
          otro.nombre,
          "otro registro de nivel #{otro.nivel}",
          "se importó #{primero.nombre}; declare registro: \"#{otro.nombre}\" para este"
        )
      end)

    {:ok, primero, avisos}
  end

  defp elegir_registro(raices, nombre) do
    case Enum.find(raices, &(&1.nombre == String.upcase(nombre))) do
      nil ->
        {:error,
         [
           Diagnostico.nuevo(
             tipo: :layout,
             esperado: "un registro llamado #{nombre}",
             recibido: Enum.map_join(raices, ", ", & &1.nombre),
             causa_probable: "registro: nombra un nivel 01 del copybook"
           )
         ]}

      registro ->
        {:ok, registro, []}
    end
  end

  # ------------------------------------------------------------ los campos

  defp campos_de(hijos, herencia) do
    {listas, avisos} =
      Enum.map_reduce(hijos, [], fn hijo, avisos ->
        {campos, nuevos} = campo(hijo, herencia)
        {campos, avisos ++ nuevos}
      end)

    {Enum.concat(listas), avisos}
  end

  defp campo(%{renames: true} = e, _herencia),
    do: {[], [aviso(e.linea, e.nombre, "un nivel 66 RENAMES", "no ocupa posiciones y se omitió")]}

  defp campo(%{redefines: redefinido} = e, _herencia) when not is_nil(redefinido) do
    {[],
     [
       aviso(
         e.linea,
         e.nombre,
         "REDEFINES #{redefinido}",
         "se dejó la definición de #{redefinido}: una :variante necesita el campo que elige " <>
           "la forma, y el copybook no lo dice; declare tipo: :variante, segun: ..."
       )
     ]}
  end

  defp campo(%{hijos: [_ | _]} = e, herencia) do
    herencia = %{uso: e.uso || herencia.uso, signo: e.signo || herencia.signo}
    {internos, avisos} = campos_de(e.hijos, herencia)
    {internos, avisos_unicos} = nombres_unicos(internos)
    avisos = avisos ++ avisos_unicos ++ avisos_de(e)

    if e.occurs,
      do: {[[nombre: nombre(e), tipo: :grupo, repetir: e.occurs, campos: internos]], avisos},
      else: {internos, avisos}
  end

  defp campo(e, herencia) do
    e = %{e | uso: e.uso || herencia.uso, signo: e.signo || herencia.signo}
    {opciones, avisos} = elemental(e)
    avisos = avisos ++ avisos_de(e)

    cond do
      opciones[:largo] == 0 ->
        {[], avisos}

      e.occurs ->
        {[[nombre: nombre(e), tipo: :grupo, repetir: e.occurs, campos: [opciones]]], avisos}

      true ->
        {[opciones], avisos}
    end
  end

  defp avisos_de(e) do
    [
      e.depending &&
        aviso(
          e.linea,
          e.nombre,
          "OCCURS DEPENDING ON #{e.depending}",
          "un registro de largo variable no tiene equivalente; se importó con el máximo, #{e.occurs}"
        ),
      e.sync &&
        aviso(
          e.linea,
          e.nombre,
          "SYNCHRONIZED",
          "no se agregaron los bytes de alineación; si el compilador los inserta, declárelos como :relleno"
        )
    ]
    |> Enum.filter(& &1)
  end

  defp elemental(%{pic: nil} = e) do
    case largo_sin_pic(e.uso) do
      nil -> {relleno(e, 0), [aviso(e.linea, e.nombre, "un campo elemental sin PIC", "se omitió")]}
      largo -> {relleno(e, largo), [sin_equivalente(e, largo)]}
    end
  end

  defp elemental(e) do
    case picture(e.pic) do
      {:alfanumerico, largo} ->
        alfanumerico(e, largo)

      {:numerico, digitos} ->
        numerico(e, digitos)

      {:nacional, largo} ->
        {relleno(e, 2 * largo), [sin_equivalente(e, 2 * largo)]}

      {:editado, largo} ->
        editado(e, largo)

      {:error, causa, largo} ->
        {relleno(e, largo), [aviso(e.linea, e.nombre, "PIC #{e.pic}", causa)]}
    end
  end

  defp largo_sin_pic(uso) when uso in ["COMP-1", "COMPUTATIONAL-1", "POINTER", "INDEX"], do: 4
  defp largo_sin_pic(uso) when uso in ["COMP-2", "COMPUTATIONAL-2"], do: 8
  defp largo_sin_pic(_uso), do: nil

  defp alfanumerico(e, largo) do
    {en, descripcion, avisos} = condiciones(e, :texto)

    opciones =
      if filler?(e),
        do: [nombre: :filler, largo: largo, tipo: :relleno],
        else: [nombre: nombre(e), largo: largo] ++ en ++ [descripcion: descripcion]

    avisos =
      if e.justificado,
        do:
          avisos ++
            [
              aviso(
                e.linea,
                e.nombre,
                "JUSTIFIED RIGHT",
                "al escribir, el texto sale alineado a la izquierda"
              )
            ],
        else: avisos

    {opciones, avisos ++ valor_sin_equivalente(e)}
  end

  defp editado(e, largo) do
    aviso =
      aviso(
        e.linea,
        e.nombre,
        "PIC #{e.pic}, un picture editado",
        "se importó como :texto; el valor queda como el texto formateado"
      )

    {[nombre: nombre(e), largo: largo, descripcion: declaracion(e)], [aviso]}
  end

  defp numerico(e, %{enteros: enteros, decimales: decimales, signo?: signo?}) do
    digitos = enteros + decimales

    cond do
      filler?(e) ->
        {relleno_numerico(e, largo_numerico(e, digitos, signo?)), []}

      e.uso in @empaquetados ->
        empaquetado(e, digitos, decimales, signo?)

      e.uso in @binarios ->
        largo = binario(digitos)
        {relleno(e, largo), [sin_equivalente(e, largo)]}

      e.uso in [nil, "DISPLAY"] ->
        zoned(e, digitos, decimales, signo?)

      true ->
        {relleno(e, digitos), [sin_equivalente(e, digitos)]}
    end
  end

  defp largo_numerico(e, digitos, signo?) do
    cond do
      e.uso in @empaquetados -> div(digitos, 2) + 1
      e.uso in @binarios -> binario(digitos)
      signo? and match?({_, true}, e.signo) -> digitos + 1
      true -> digitos
    end
  end

  defp binario(digitos) when digitos <= 4, do: 2
  defp binario(digitos) when digitos <= 9, do: 4
  defp binario(_digitos), do: 8

  defp empaquetado(e, digitos, decimales, signo?) do
    {en, descripcion, avisos} = condiciones(e, tipo_numerico(decimales))

    opciones =
      [nombre: nombre(e), largo: div(digitos, 2) + 1, tipo: :empaquetado] ++
        if(decimales > 0, do: [precision: decimales], else: []) ++
        if(signo?, do: [], else: [sin_signo: true]) ++
        opcional(e) ++ en ++ [descripcion: descripcion]

    {opciones, avisos ++ valor_sin_equivalente(e)}
  end

  defp zoned(e, digitos, decimales, signo?) do
    {signo, largo, avisos_signo} = signo_zoned(e, digitos, signo?)
    {en, descripcion, avisos} = condiciones(e, tipo_numerico(decimales))

    opciones =
      [nombre: nombre(e), largo: largo] ++
        tipo_zoned(decimales) ++ signo ++ opcional(e) ++ en ++ [descripcion: descripcion]

    {opciones, avisos_signo ++ avisos ++ valor_sin_equivalente(e)}
  end

  defp tipo_zoned(0), do: [tipo: :entero]
  defp tipo_zoned(decimales), do: [tipo: :decimal, precision: decimales]

  defp tipo_numerico(0), do: :entero
  defp tipo_numerico(_decimales), do: :decimal

  defp signo_zoned(_e, digitos, false), do: {[], digitos, []}
  defp signo_zoned(%{signo: nil}, digitos, true), do: {[signo: :sobreimpreso], digitos, []}

  defp signo_zoned(%{signo: {"TRAILING", false}}, digitos, true),
    do: {[signo: :sobreimpreso], digitos, []}

  defp signo_zoned(%{signo: {lado, true}} = e, digitos, true) do
    signo = if lado == "LEADING", do: :inicial, else: :final

    aviso =
      aviso(
        e.linea,
        e.nombre,
        "SIGN #{lado} SEPARATE",
        "se lee con signo: #{inspect(signo)}; al escribir, un positivo sale sin el +"
      )

    {[signo: signo], digitos + 1, [aviso]}
  end

  defp signo_zoned(%{signo: {"LEADING", false}} = e, digitos, true) do
    aviso =
      aviso(
        e.linea,
        e.nombre,
        "SIGN LEADING sin SEPARATE",
        "el signo sobreimpreso en el primer dígito no tiene equivalente; se importó sin signo"
      )

    {[], digitos, [aviso]}
  end

  defp opcional(%{blank_when_zero: true}), do: [opcional: true]
  defp opcional(_e), do: []

  # Los 88: los valores simples son el catálogo (`en:`), y los nombres van a
  # la descripción. Un rango o una figurativa no se traducen a `en:`.
  defp condiciones(%{condiciones: []} = e, _tipo), do: {[], declaracion(e), []}

  defp condiciones(e, tipo) do
    texto =
      Enum.map_join(e.condiciones, ", ", fn c ->
        "88 #{c.nombre} " <> Enum.map_join(c.valores, " ", &mostrar_valor/1)
      end)

    descripcion = declaracion(e) <> "; " <> texto
    valores = Enum.flat_map(e.condiciones, & &1.valores)

    case catalogo(valores, tipo) do
      {:ok, en} ->
        {[en: Enum.uniq(en)], descripcion, []}

      :error ->
        aviso =
          aviso(
            e.linea,
            e.nombre,
            "niveles 88 con rangos, figurativas o valores de otro tipo",
            "quedaron en la descripción, sin en:"
          )

        {[], descripcion, [aviso]}
    end
  end

  defp catalogo(valores, tipo) do
    Enum.reduce_while(valores, {:ok, []}, fn valor, {:ok, acumulados} ->
      case valor_de(valor, tipo) do
        {:ok, v} -> {:cont, {:ok, acumulados ++ [v]}}
        :error -> {:halt, :error}
      end
    end)
  end

  defp valor_de({:texto, texto}, :texto), do: {:ok, String.trim_trailing(texto)}

  defp valor_de({:numero, numero}, :entero) do
    case Integer.parse(numero) do
      {n, ""} -> {:ok, n}
      _ -> :error
    end
  end

  defp valor_de({:figurativa, z}, :entero) when z in ["ZERO", "ZEROS", "ZEROES"], do: {:ok, 0}
  defp valor_de(_valor, _tipo), do: :error

  defp mostrar_valor({:texto, texto}), do: "'#{texto}'"
  defp mostrar_valor({:numero, numero}), do: numero
  defp mostrar_valor({:figurativa, f}), do: f

  defp mostrar_valor({:rango, desde, hasta}),
    do: "#{mostrar_valor(desde)} THRU #{mostrar_valor(hasta)}"

  defp valor_sin_equivalente(%{valores: []}), do: []

  defp valor_sin_equivalente(e) do
    [
      aviso(
        e.linea,
        e.nombre,
        "VALUE en un campo",
        "un valor inicial es del programa, no del archivo; se omitió"
      )
    ]
  end

  defp relleno(e, largo) do
    [nombre: if(filler?(e), do: :filler, else: nombre(e)), largo: largo, tipo: :relleno]
  end

  defp relleno_numerico(e, largo) do
    if Enum.any?(e.valores, &match?({:figurativa, z} when z in ["ZERO", "ZEROS", "ZEROES"], &1)),
      do: [nombre: :filler, largo: largo, tipo: :relleno, relleno: "0"],
      else: [nombre: :filler, largo: largo, tipo: :relleno]
  end

  defp sin_equivalente(e, largo) do
    uso = e.uso || "NATIONAL"

    aviso(
      e.linea,
      e.nombre,
      "#{declaracion(e)}",
      "#{uso} no tiene equivalente; se importó como :relleno de #{largo} bytes para no correr " <>
        "las posiciones siguientes"
    )
  end

  defp declaracion(e) do
    [e.nombre, e.pic && "PIC #{e.pic}", e.uso, signo_texto(e.signo)]
    |> Enum.filter(& &1)
    |> Enum.join(" ")
  end

  defp signo_texto(nil), do: nil
  defp signo_texto({lado, true}), do: "SIGN #{lado} SEPARATE"
  defp signo_texto({lado, false}), do: "SIGN #{lado}"

  defp filler?(e), do: e.nombre == "FILLER"

  defp nombre(e), do: atomo(e.nombre)

  defp atomo(nombre),
    do: nombre |> String.downcase() |> String.replace("-", "_") |> String.to_atom()

  # ------------------------------------------------------------ el picture

  @doc false
  # La forma de un PIC: alfanumérico, numérico (con sus dígitos), nacional o
  # editado, con su largo en posiciones.
  @spec picture(String.t()) :: tuple()
  def picture(pic) do
    case expandir(pic) do
      {:ok, simbolos} -> clasificar(simbolos)
      :error -> {:error, "el picture no se puede leer; se omitió", 0}
    end
  end

  defp expandir(pic) do
    partes = Regex.scan(~r/(.)\((\d+)\)|(.)/u, String.upcase(pic))

    {:ok,
     Enum.map_join(partes, fn
       [_, simbolo, veces] -> String.duplicate(simbolo, String.to_integer(veces))
       [_, "", "", simbolo] -> simbolo
     end)}
  rescue
    _ -> :error
  end

  defp clasificar(simbolos) do
    cond do
      simbolos =~ ~r/^S?9*(V9*)?$/ and simbolos =~ "9" ->
        [enteros | decimales] = simbolos |> String.trim_leading("S") |> String.split("V")

        {:numerico,
         %{
           enteros: String.length(enteros),
           decimales: decimales |> Enum.join() |> String.length(),
           signo?: String.starts_with?(simbolos, "S")
         }}

      simbolos =~ ~r/P/ and simbolos =~ ~r/^S?[9PV]+$/ ->
        {:error,
         "un factor de escala P no tiene equivalente; se importó como :relleno, declárelo a mano",
         simbolos |> String.replace(["S", "V", "P"], "") |> String.length()}

      simbolos =~ ~r/^[XA9]+$/ ->
        {:alfanumerico, String.length(simbolos)}

      simbolos =~ ~r/^[NG]+$/ ->
        {:nacional, String.length(simbolos)}

      true ->
        {:editado, simbolos |> String.replace("V", "") |> String.length()}
    end
  end

  # ------------------------------------------------------------ nombres

  # Dos campos con el mismo nombre en un nivel (aplanar grupos los junta):
  # los rellenos se numeran sin aviso, el resto con uno.
  defp nombres_unicos(campos) do
    {campos, {_vistos, avisos}} =
      Enum.map_reduce(campos, {%{}, []}, fn campo, {vistos, avisos} ->
        nombre = campo[:nombre]
        veces = Map.get(vistos, nombre, 0) + 1
        vistos = Map.put(vistos, nombre, veces)

        if veces == 1,
          do: {campo, {vistos, avisos}},
          else: renombrar(campo, veces, vistos, avisos)
      end)

    {campos, avisos}
  end

  defp renombrar(campo, veces, vistos, avisos) do
    nombre = campo[:nombre]
    nuevo = String.to_atom("#{nombre}_#{veces}")
    avisos = if campo[:tipo] == :relleno, do: avisos, else: avisos ++ [repetido(nombre, nuevo)]
    {Keyword.put(campo, :nombre, nuevo), {vistos, avisos}}
  end

  defp repetido(nombre, nuevo) do
    Diagnostico.nuevo(
      tipo: :layout,
      gravedad: :advertencia,
      campo: nuevo,
      esperado: "nombres únicos en el registro",
      recibido: "#{nombre} repetido",
      causa_probable:
        "dos grupos del copybook tienen un campo con el mismo nombre; se renombró #{nuevo}"
    )
  end

  # ------------------------------------------------------------ diagnósticos

  defp aviso(linea, nombre, recibido, causa) do
    Diagnostico.nuevo(
      tipo: :layout,
      gravedad: :advertencia,
      linea: linea,
      campo: nombre && atomo(nombre),
      esperado: "una construcción con equivalente en el layout",
      recibido: recibido,
      causa_probable: causa
    )
  end

  defp error(linea, nombre, causa) do
    Diagnostico.nuevo(
      tipo: :layout,
      linea: linea,
      campo: atomo(nombre),
      esperado: "una entrada de copybook válida",
      recibido: nombre,
      causa_probable: causa
    )
  end

  defp sin_registro do
    Diagnostico.nuevo(
      tipo: :layout,
      esperado: "al menos una entrada con número de nivel",
      recibido: "ninguna",
      causa_probable: "el archivo no parece un copybook de COBOL"
    )
  end
end
