defmodule AnchoFijo.Tipo.Empaquetado do
  @moduledoc """
  El tipo `:empaquetado`: el decimal empaquetado de COBOL (`COMP-3`), dos
  dígitos por byte y el signo en el último medio byte.

  Un `PIC S9(7)V99 COMP-3` ocupa cinco bytes: nueve dígitos y el signo.
  12.345,67 es `00 12 34 56 7C` y -12.345,67 es `00 12 34 56 7D`:

      [nombre: :saldo, largo: 5, tipo: :empaquetado, precision: 2]

  `:largo` son bytes, y caben `2 * largo - 1` dígitos. Con `:precision` el
  valor es `{unidades, precision}`, como en `:decimal`; sin ella, un entero.

      iex> campo = AnchoFijo.Campo.nuevo!(nombre: :saldo, posicion: 1, largo: 5, tipo: :empaquetado, precision: 2)
      iex> AnchoFijo.Campo.extraer(campo, <<0x00, 0x12, 0x34, 0x56, 0x7D>>)
      {:ok, {-1234567, 2}}
      iex> AnchoFijo.Campo.formatear(campo, {1234567, 2}, %{})
      {:ok, <<0x00, 0x12, 0x34, 0x56, 0x7C>>, []}

  ## El signo

  Al leer, el último medio byte `C`, `A`, `E` o `F` es positivo, y `D` o `B`
  negativo. Al escribir sale `C` o `D`, o `F` con `sin_signo: true` (un
  `PIC 9 COMP-3`), que no admite negativos.

  ## Blancos

  Un campo en blancos (`0x40`, el espacio EBCDIC, o `0x20`) o en low-values
  (`0x00`) es un campo vacío: `nil` con `opcional: true`, un diagnóstico sin
  él. Un `nil` en un campo opcional se escribe en blancos, en el encoding
  del layout.

  ## Sin conversión previa

  Un campo empaquetado no es texto en ningún encoding. El layout mide en
  bytes (`unidad: :bytes`, el default; con `:caracteres` es un layout
  inválido) y el archivo se lee tal como sale del mainframe: un `iconv` o
  una transferencia en modo texto traducen esos bytes como si fueran
  letras, y el monto se pierde sin que nada lo avise.
  """

  @behaviour AnchoFijo.Tipo

  alias AnchoFijo.Campo
  alias AnchoFijo.Tipo

  @impl true
  def opciones, do: [:precision, :sin_signo]

  @impl true
  def validar(%Campo{} = campo) do
    validar_precision(campo) ++ validar_sin_signo(campo) ++ validar_nulos(campo)
  end

  defp validar_precision(%Campo{precision: nil}), do: []

  defp validar_precision(%Campo{precision: precision, largo: largo} = campo)
       when is_integer(precision) and precision >= 0 do
    if precision <= digitos(largo),
      do: [],
      else: [
        Tipo.falla(
          campo,
          "una :precision de a lo más #{digitos(largo)}, los dígitos que caben en #{largo} bytes",
          precision,
          "cada byte empaquetado lleva dos dígitos, salvo el último, que lleva uno y el signo"
        )
      ]
  end

  defp validar_precision(%Campo{precision: precision} = campo),
    do: [Tipo.falla(campo, "una :precision entera no negativa", precision, nil)]

  defp validar_sin_signo(%Campo{opciones: %{sin_signo: valor}} = campo)
       when not is_boolean(valor),
       do: [Tipo.falla(campo, ":sin_signo true o false", valor, nil)]

  defp validar_sin_signo(_campo), do: []

  # Un centinela de :nulos es un texto, y un empaquetado no es texto.
  defp validar_nulos(%Campo{reglas: %{nulos: nil}}), do: []

  defp validar_nulos(%Campo{} = campo) do
    [
      Tipo.falla(
        campo,
        "ningún :nulos en un campo :empaquetado",
        campo.reglas.nulos,
        "los centinelas son textos y un empaquetado son bytes; los blancos y los " <>
          "low-values se leen como nil con opcional: true"
      )
    ]
  end

  @impl true
  def leer("", campo, contexto), do: {:error, Tipo.vacio(campo, contexto)}

  def leer(bytes, %Campo{} = campo, contexto) do
    case desempaquetar(bytes) do
      {:ok, unidades} ->
        {:ok, valor(unidades, campo)}

      {:error, causa} ->
        {:error,
         Tipo.diagnostico(campo, contexto,
           esperado: "#{digitos(campo.largo)} dígitos empaquetados (COMP-3) y el signo",
           recibido: hex(bytes),
           causa_probable: causa
         )}
    end
  end

  @doc false
  # Si el tramo es un campo en blanco: espacios ASCII o EBCDIC, o low-values.
  @spec en_blanco?(binary()) :: boolean()
  def en_blanco?(<<byte, resto::binary>>) when byte in [0x20, 0x40, 0x00],
    do: solo?(resto, byte)

  def en_blanco?(_bytes), do: false

  defp solo?(<<>>, _byte), do: true
  defp solo?(<<byte, resto::binary>>, byte), do: solo?(resto, byte)
  defp solo?(_resto, _byte), do: false

  @doc """
  Los dígitos y el signo de un campo empaquetado, como entero.

      iex> AnchoFijo.Tipo.Empaquetado.desempaquetar(<<0x12, 0x34, 0x5F>>)
      {:ok, 12345}
      iex> AnchoFijo.Tipo.Empaquetado.desempaquetar(<<0x12, 0x3A, 0x5C>>)
      {:error, "el medio byte 4 es 0xA, que no es un dígito: el campo no es empaquetado o empieza en otra posición"}
  """
  @spec desempaquetar(binary()) :: {:ok, integer()} | {:error, String.t()}
  def desempaquetar(bytes) when byte_size(bytes) >= 1 do
    cuerpo = binary_part(bytes, 0, byte_size(bytes) - 1)
    <<ultimo::4, signo::4>> = binary_part(bytes, byte_size(bytes) - 1, 1)
    medios = for(<<medio::4 <- cuerpo>>, do: medio) ++ [ultimo]

    case Enum.find_index(medios, &(&1 > 9)) do
      nil when signo >= 0xA ->
        {:ok, signo(signo) * Integer.undigits(medios)}

      nil ->
        {:error,
         "el último medio byte es 0x#{Integer.to_string(signo, 16)}, que no es un signo " <>
           "(C, D o F): el campo no es empaquetado, o es un COMP sin signo"}

      indice ->
        {:error,
         "el medio byte #{indice + 1} es 0x#{Integer.to_string(Enum.at(medios, indice), 16)}, " <>
           "que no es un dígito: el campo no es empaquetado o empieza en otra posición"}
    end
  end

  defp signo(medio) when medio in [0xB, 0xD], do: -1
  defp signo(_medio), do: 1

  @doc """
  El entero en `largo` bytes empaquetados, con el signo `C`, `D` o, sin
  signo, `F`. `{:error, causa}` si no cabe o es negativo en un campo sin
  signo.

      iex> AnchoFijo.Tipo.Empaquetado.empaquetar(-125, 3, false)
      {:ok, <<0x00, 0x12, 0x5D>>}
      iex> AnchoFijo.Tipo.Empaquetado.empaquetar(125, 2, true)
      {:ok, <<0x12, 0x5F>>}
      iex> AnchoFijo.Tipo.Empaquetado.empaquetar(1000, 2, false)
      {:error, "el valor tiene 4 dígitos y en 2 bytes empaquetados caben 3"}
  """
  @spec empaquetar(integer(), pos_integer(), boolean()) :: {:ok, binary()} | {:error, String.t()}
  def empaquetar(unidades, _largo, true) when unidades < 0,
    do: {:error, "el campo es sin signo (sin_signo: true, un PIC 9 COMP-3) y el valor es negativo"}

  def empaquetar(unidades, largo, sin_signo?) do
    cifras = Integer.digits(abs(unidades))
    caben = digitos(largo)

    if length(cifras) > caben do
      {:error,
       "el valor tiene #{length(cifras)} dígitos y en #{largo} bytes empaquetados caben #{caben}"}
    else
      signo =
        cond do
          sin_signo? -> 0xF
          unidades < 0 -> 0xD
          true -> 0xC
        end

      medios = List.duplicate(0, caben - length(cifras)) ++ cifras ++ [signo]
      {:ok, for([alto, bajo] <- Enum.chunk_every(medios, 2), into: <<>>, do: <<alto::4, bajo::4>>)}
    end
  end

  @doc false
  # Lo que se puede escribir, en unidades: con :precision, la tupla del
  # campo y lo que acepta un :decimal; sin ella, un entero.
  @spec a_unidades(term(), Campo.t()) :: {:ok, integer()} | {:error, String.t()}
  def a_unidades(valor, %Campo{precision: nil}) when is_integer(valor), do: {:ok, valor}

  def a_unidades(_valor, %Campo{precision: nil}),
    do: {:error, "un campo :empaquetado sin :precision se escribe desde un entero"}

  def a_unidades({unidades, precision}, %Campo{precision: precision}) when is_integer(unidades),
    do: {:ok, unidades}

  def a_unidades({unidades, otra}, %Campo{} = campo) when is_integer(unidades) and is_integer(otra),
    do:
      {:error,
       "la precisión del valor (#{otra}) no es la del campo (#{campo.precision}); escalar acá " <>
         "es donde se pierde el peso, convierta antes"}

  def a_unidades(valor, %Campo{} = campo)
      when is_integer(valor) or is_binary(valor) or is_struct(valor, Decimal),
      do: Tipo.Decimal.a_unidades(valor, campo)

  def a_unidades(_valor, %Campo{precision: precision}),
    do: {:error, "un monto {unidades, #{precision}}, un entero (en unidades enteras) o un Decimal"}

  @doc false
  # El valor leído: un entero sin :precision, la tupla con ella.
  @spec valor(integer(), Campo.t()) :: integer() | {integer(), non_neg_integer()}
  def valor(unidades, %Campo{precision: nil}), do: unidades
  def valor(unidades, %Campo{precision: precision}), do: {unidades, precision}

  @doc false
  @spec digitos(pos_integer()) :: pos_integer()
  def digitos(largo) when is_integer(largo), do: 2 * largo - 1

  @doc false
  # Los bytes de un diagnóstico, legibles: `00 12 3F`.
  @spec hex(binary()) :: String.t()
  def hex(bytes) do
    for(<<byte <- bytes>>, do: byte |> Integer.to_string(16) |> String.pad_leading(2, "0"))
    |> Enum.join(" ")
  end
end
