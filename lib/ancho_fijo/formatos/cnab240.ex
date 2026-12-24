defmodule AnchoFijo.Formatos.Cnab240 do
  @fuente "FEBRABAN, «Layout Padrão Febraban 240 posições», versão 10.11 de 21/08/2023 " <>
            "(seções 2.2 Header e Trailer do Arquivo e 3.1.2 Pagamento através de Crédito " <>
            "em Conta, Cheque, OP, TED, Pix), publicada em https://cmsarquivos.febraban.org.br; " <>
            "posições contrastadas com a versão 11.0 preliminar de 11/09/2026, que só muda " <>
            "o Número de Inscrição para alfanumérico; ambas consultadas el 2026-12-24."

  @moduledoc """
  CNAB 240 de FEBRABAN: el formato de intercambio entre bancos y empresas de
  Brasil, en su servicio de pagos (crédito en cuenta, cheque, OP, TED, Pix).

  Registros de 240 posiciones. El tipo de registro está en la posición 8:
  header de archivo (0), header de lote (1), detalle (3), trailer de lote
  (5) y trailer de archivo (9); un detalle dice su segmento en la posición
  14. Este módulo trae los segmentos A (el pago) y B (los datos del
  favorecido). Un archivo es un header, uno o más lotes —cada uno header,
  detalles y trailer— y un trailer.

  ## Fuente

  #{@fuente}

  Los nombres de los campos son los de la norma, en portugués y en
  `snake_case`, para verificar el layout campo por campo contra el manual:
  `valor_do_pagamento` es "Valor do Pagamento", posiciones 120 a 134 del
  segmento A. Los nombres de los tipos de registro también, porque así los
  llaman los bancos.

  ## El CNPJ alfanumérico

  Desde julio de 2026 la Receita Federal emite CNPJ con letras, y la versión
  11.0 (preliminar) del manual cambia el "Número de Inscrição" de numérico a
  alfanumérico sin moverlo: posiciones 19 a 32 de los dos headers y del
  segmento B. Acá esos campos son `:texto` en la vigencia 10.11, así que un
  archivo de la 11.0 de estos registros se lee con el mismo layout. Un CNPJ
  o un CPF nunca son un número: los ceros a la izquierda son parte del dato.
  Lo mismo los códigos de banco, agencia y cuenta.

  ## Qué valida la librería y qué valida este módulo

  `AnchoFijo.parsear/3` con `AnchoFijo.Formatos.cnab240/1` reconoce cada
  registro por su tipo y su segmento, lo lee con su layout y verifica que
  haya un header y un trailer de archivo. Lo propio del CNAB lo hace
  `validar/1` sobre los registros leídos:

    * en cada lote: la cantidad de registros (header, detalles y trailer,
      G057), la suma de los valores de los segmentos A (P007) y la de sus
      cantidades de moneda (G058); que todos los registros traigan el número
      del lote del header; que los detalles se numeren 1, 2, 3... (G038);
    * en el archivo: la cantidad de lotes (G049) y la de registros (G056);
      que los lotes se numeren 0001, 0002... (G002);
    * la estructura: un detalle o un trailer sin header de lote, un header
      con el lote anterior sin cerrar, un lote sin cerrar, un segmento B sin
      su segmento A.

  Cada desacuerdo es un `AnchoFijo.Diagnostico` de tipo `:control` o
  `:estructura`, con la línea del registro, el valor calculado, el declarado
  y de qué se calculó. `lotes/1` arma la estructura anidada.

  ## Lo que no está

  Los otros servicios (cobranza, títulos, tributos, extracto) tienen otro
  header de lote y otros segmentos. Los montos vienen en centavos,
  `{unidades, 2}`, y la cantidad de moneda con cinco decimales. La "data
  real" de una remesa viene en ceros: se lee como `nil` y se escribe en
  ceros, con `nulos: ["00000000"]`. Los campos
  "Informação 10, 11 y 12" del segmento B se leen enteros, como texto: su
  contenido depende de la forma de iniciación (dirección o clave Pix). Que
  cada A traiga su B no se exige: el manual lo marca obligatorio, pero hay
  bancos que no lo piden.
  """

  alias AnchoFijo.Diagnostico
  alias AnchoFijo.Layout
  alias AnchoFijo.Multiregistro

  @largo 240

  # G005: isento o no informado, CPF, CNPJ, PIS/PASEP, otros.
  @tipos_de_inscricao ["0", "1", "2", "3", "9"]

  @typedoc "Un lote armado por `lotes/1`."
  @type lote :: %{
          header: map(),
          pagamentos: [%{segmento_a: map(), segmento_b: [map()]}],
          trailer: map() | nil
        }

  @doc "La fuente de la que se transcribió el formato."
  @spec fuente() :: String.t()
  def fuente, do: @fuente

  @doc """
  El multiregistro del formato, para `AnchoFijo.parsear/3`,
  `AnchoFijo.stream/3` y `AnchoFijo.escribir/3`.

  El discriminador es una función porque el CNAB es compuesto: el tipo de
  registro en la posición 8 y, en los detalles, el segmento en la 14.
  """
  @spec multiregistro() :: Multiregistro.t()
  def multiregistro do
    Multiregistro.nuevo!(
      nombre: "CNAB 240 (FEBRABAN), pagamentos",
      discriminador: [por: &__MODULE__.tipo/2],
      orden: :libre,
      registros: [
        header_de_arquivo: [cantidad: :uno, layout: header_de_arquivo()],
        header_de_lote: [cantidad: :al_menos_uno, layout: header_de_lote()],
        segmento_a: [cantidad: :al_menos_uno, layout: segmento_a()],
        segmento_b: [cantidad: :varios, layout: segmento_b()],
        trailer_de_lote: [cantidad: :al_menos_uno, layout: trailer_de_lote()],
        trailer_de_arquivo: [cantidad: :uno, layout: trailer_de_arquivo()]
      ]
    )
  end

  @doc """
  El tipo de un registro por su posición 8 y, si es un detalle, por su
  segmento en la 14. `nil` si no es ninguno de los que trae este módulo.

      iex> AnchoFijo.Formatos.Cnab240.tipo("34100013A" <> String.duplicate(" ", 231), 2)
      nil
      iex> AnchoFijo.Formatos.Cnab240.tipo("3410001300001A" <> String.duplicate(" ", 226), 3)
      :segmento_a
  """
  @spec tipo(binary(), pos_integer()) :: atom() | nil
  def tipo(linea, _numero) when byte_size(linea) >= 8 do
    case binary_part(linea, 7, 1) do
      "0" -> :header_de_arquivo
      "1" -> :header_de_lote
      "3" -> segmento(linea)
      "5" -> :trailer_de_lote
      "9" -> :trailer_de_arquivo
      _otro -> nil
    end
  end

  def tipo(_linea, _numero), do: nil

  defp segmento(linea) when byte_size(linea) >= 14 do
    case binary_part(linea, 13, 1) do
      "A" -> :segmento_a
      "B" -> :segmento_b
      _otro -> nil
    end
  end

  defp segmento(_linea), do: nil

  # ---------------------------------------------------------------- layouts

  # Banco, lote y tipo de registro: las ocho primeras posiciones de todos.
  defp controle(tipo) do
    [
      [nombre: :codigo_do_banco, largo: 3],
      [nombre: :lote_de_servico, largo: 4, tipo: :entero],
      [nombre: :tipo_de_registro, largo: 1, tipo: :constante, valor: tipo]
    ]
  end

  # Inscripción, convenio y cuenta de la empresa: posiciones 18 a 102 de los
  # dos headers.
  defp empresa do
    [
      [nombre: :tipo_de_inscricao, largo: 1, en: @tipos_de_inscricao],
      [nombre: :numero_de_inscricao, largo: 14],
      [nombre: :codigo_do_convenio, largo: 20],
      [nombre: :agencia, largo: 5],
      [nombre: :dv_agencia, largo: 1],
      [nombre: :conta, largo: 12],
      [nombre: :dv_conta, largo: 1],
      [nombre: :dv_agencia_conta, largo: 1],
      [nombre: :nome_da_empresa, largo: 30]
    ]
  end

  @doc "Registro Header de Arquivo, tipo 0."
  @spec header_de_arquivo() :: Layout.t()
  def header_de_arquivo do
    Layout.nuevo!(
      nombre: "CNAB 240 header de arquivo",
      largo: @largo,
      identidad: [campos: [:codigo_do_banco, :codigo_do_convenio, :numero_sequencial_do_arquivo]],
      campos:
        controle("0") ++
          [[nombre: :uso_febraban_9, largo: 9, tipo: :relleno]] ++
          empresa() ++
          [
            [nombre: :nome_do_banco, largo: 30],
            [nombre: :uso_febraban_133, largo: 10, tipo: :relleno],
            [nombre: :codigo_remessa_retorno, largo: 1, en: ["1", "2"]],
            [nombre: :data_de_geracao, largo: 8, tipo: :fecha, formato: :ddmmaaaa],
            [nombre: :hora_de_geracao, largo: 6, tipo: :hora, formato: :hhmmss],
            [nombre: :numero_sequencial_do_arquivo, largo: 6, tipo: :entero],
            [nombre: :versao_do_layout_do_arquivo, largo: 3],
            [nombre: :densidade_de_gravacao, largo: 5],
            [nombre: :reservado_banco, largo: 20],
            [nombre: :reservado_empresa, largo: 20],
            [nombre: :uso_febraban_212, largo: 29, tipo: :relleno]
          ]
    )
  end

  @doc "Registro Header de Lote del servicio de pagos, tipo 1."
  @spec header_de_lote() :: Layout.t()
  def header_de_lote do
    Layout.nuevo!(
      nombre: "CNAB 240 header de lote (pagamentos)",
      largo: @largo,
      campos:
        controle("1") ++
          [
            [nombre: :tipo_da_operacao, largo: 1],
            [nombre: :tipo_do_servico, largo: 2],
            [nombre: :forma_de_lancamento, largo: 2],
            [nombre: :versao_do_layout_do_lote, largo: 3],
            [nombre: :uso_febraban_17, largo: 1, tipo: :relleno]
          ] ++
          empresa() ++
          [
            [nombre: :mensagem, largo: 40],
            [nombre: :logradouro, largo: 30],
            [nombre: :numero_do_local, largo: 5],
            [nombre: :complemento, largo: 15],
            [nombre: :cidade, largo: 20],
            [nombre: :cep, largo: 5],
            [nombre: :complemento_do_cep, largo: 3],
            [nombre: :estado, largo: 2],
            [nombre: :indicativo_forma_de_pagamento, largo: 2],
            [nombre: :uso_febraban_225, largo: 6, tipo: :relleno],
            [nombre: :ocorrencias, largo: 10]
          ]
    )
  end

  @doc "Registro Detalhe, Segmento A: el pago."
  @spec segmento_a() :: Layout.t()
  def segmento_a do
    Layout.nuevo!(
      nombre: "CNAB 240 segmento A",
      largo: @largo,
      campos:
        controle("3") ++
          [
            [nombre: :numero_do_registro, largo: 5, tipo: :entero],
            [nombre: :segmento, largo: 1, tipo: :constante, valor: "A"],
            [nombre: :tipo_de_movimento, largo: 1],
            [nombre: :codigo_da_instrucao, largo: 2],
            [nombre: :codigo_da_camara, largo: 3],
            [nombre: :banco_do_favorecido, largo: 3],
            [nombre: :agencia_do_favorecido, largo: 5],
            [nombre: :dv_agencia_do_favorecido, largo: 1],
            [nombre: :conta_do_favorecido, largo: 12],
            [nombre: :dv_conta_do_favorecido, largo: 1],
            [nombre: :dv_agencia_conta_do_favorecido, largo: 1],
            [nombre: :nome_do_favorecido, largo: 30],
            [nombre: :seu_numero, largo: 20],
            [nombre: :data_do_pagamento, largo: 8, tipo: :fecha, formato: :ddmmaaaa],
            [nombre: :tipo_da_moeda, largo: 3],
            [nombre: :quantidade_da_moeda, largo: 15, tipo: :decimal, precision: 5],
            [nombre: :valor_do_pagamento, largo: 15, tipo: :decimal, precision: 2],
            [nombre: :nosso_numero, largo: 20],
            [
              nombre: :data_real,
              largo: 8,
              tipo: :fecha,
              formato: :ddmmaaaa,
              nulos: ["00000000"],
              opcional: true
            ],
            [nombre: :valor_real, largo: 15, tipo: :decimal, precision: 2],
            [nombre: :outras_informacoes, largo: 40],
            [nombre: :finalidade_doc, largo: 2],
            [nombre: :finalidade_ted, largo: 5],
            [nombre: :finalidade_complementar, largo: 2],
            [nombre: :uso_febraban_227, largo: 3, tipo: :relleno],
            [nombre: :aviso_ao_favorecido, largo: 1],
            [nombre: :ocorrencias, largo: 10]
          ]
    )
  end

  @doc "Registro Detalhe, Segmento B: la inscripción y los datos del favorecido."
  @spec segmento_b() :: Layout.t()
  def segmento_b do
    Layout.nuevo!(
      nombre: "CNAB 240 segmento B",
      largo: @largo,
      campos:
        controle("3") ++
          [
            [nombre: :numero_do_registro, largo: 5, tipo: :entero],
            [nombre: :segmento, largo: 1, tipo: :constante, valor: "B"],
            [nombre: :forma_de_iniciacao, largo: 3],
            [nombre: :tipo_de_inscricao, largo: 1, en: @tipos_de_inscricao],
            [nombre: :numero_de_inscricao, largo: 14],
            [nombre: :informacao_10, largo: 35],
            [nombre: :informacao_11, largo: 60],
            [nombre: :informacao_12, largo: 99],
            [nombre: :codigo_ug_centralizadora, largo: 6],
            [nombre: :codigo_ispb, largo: 8]
          ]
    )
  end

  @doc "Registro Trailer de Lote, tipo 5."
  @spec trailer_de_lote() :: Layout.t()
  def trailer_de_lote do
    Layout.nuevo!(
      nombre: "CNAB 240 trailer de lote",
      largo: @largo,
      campos:
        controle("5") ++
          [
            [nombre: :uso_febraban_9, largo: 9, tipo: :relleno],
            [nombre: :quantidade_de_registros, largo: 6, tipo: :entero],
            [nombre: :somatoria_dos_valores, largo: 18, tipo: :decimal, precision: 2],
            [nombre: :somatoria_quantidade_de_moedas, largo: 18, tipo: :decimal, precision: 5],
            [nombre: :numero_aviso_de_debito, largo: 6],
            [nombre: :uso_febraban_66, largo: 165, tipo: :relleno],
            [nombre: :ocorrencias, largo: 10]
          ]
    )
  end

  @doc "Registro Trailer de Arquivo, tipo 9."
  @spec trailer_de_arquivo() :: Layout.t()
  def trailer_de_arquivo do
    Layout.nuevo!(
      nombre: "CNAB 240 trailer de arquivo",
      largo: @largo,
      campos:
        controle("9") ++
          [
            [nombre: :uso_febraban_9, largo: 9, tipo: :relleno],
            [nombre: :quantidade_de_lotes, largo: 6, tipo: :entero],
            [nombre: :quantidade_de_registros, largo: 6, tipo: :entero],
            [nombre: :quantidade_de_contas, largo: 6, tipo: :entero],
            [nombre: :uso_febraban_36, largo: 205, tipo: :relleno]
          ]
    )
  end

  # ------------------------------------------------------------------ lotes

  @doc """
  Arma los lotes a partir de la lista ordenada de registros: cada uno con su
  header, sus pagos (cada segmento A con los segmentos B que lo siguen) y su
  trailer. Lo que esté fuera de un lote se ignora acá; `validar/1` lo
  reporta.
  """
  @spec lotes([Multiregistro.registro()]) :: [lote()]
  def lotes(registros) do
    registros
    |> Enum.with_index(1)
    |> numerados()
    |> Enum.map(fn lote ->
      %{header: lote.header, pagamentos: lote.pagamentos, trailer: lote.trailer}
    end)
  end

  # Los lotes con la línea de cada registro, que es donde se reportan.
  defp numerados(numerados) do
    numerados
    |> Enum.reduce({[], nil}, fn
      {{:header_de_lote, r}, n}, {lotes, abierto} ->
        {cerrar(lotes, abierto), nuevo_lote(r, n)}

      {{:segmento_a, r}, n}, {lotes, %{} = lote} ->
        pago = %{segmento_a: r, segmento_b: []}
        {lotes, %{lote | pagamentos: [pago | lote.pagamentos], detalhes: [{r, n} | lote.detalhes]}}

      {{:segmento_b, r}, n}, {lotes, %{pagamentos: [actual | resto]} = lote} ->
        actual = %{actual | segmento_b: [r | actual.segmento_b]}
        {lotes, %{lote | pagamentos: [actual | resto], detalhes: [{r, n} | lote.detalhes]}}

      {{:segmento_b, r}, n}, {lotes, %{} = lote} ->
        {lotes, %{lote | detalhes: [{r, n} | lote.detalhes], b_sin_a: [n | lote.b_sin_a]}}

      {{:trailer_de_lote, r}, n}, {lotes, %{} = lote} ->
        {cerrar(lotes, %{lote | trailer: r, linea_trailer: n}), nil}

      _otro, acumulado ->
        acumulado
    end)
    |> then(fn {lotes, abierto} -> cerrar(lotes, abierto) end)
    |> Enum.reverse()
  end

  defp nuevo_lote(header, linea) do
    %{
      header: header,
      linea: linea,
      pagamentos: [],
      detalhes: [],
      b_sin_a: [],
      trailer: nil,
      linea_trailer: nil
    }
  end

  defp cerrar(lotes, nil), do: lotes

  defp cerrar(lotes, lote) do
    pagamentos =
      lote.pagamentos
      |> Enum.reverse()
      |> Enum.map(&%{&1 | segmento_b: Enum.reverse(&1.segmento_b)})

    [
      %{
        lote
        | pagamentos: pagamentos,
          detalhes: Enum.reverse(lote.detalhes),
          b_sin_a: Enum.reverse(lote.b_sin_a)
      }
      | lotes
    ]
  end

  # -------------------------------------------------------------- validar

  @doc """
  Verifica los controles propios del CNAB 240 sobre los registros leídos y
  devuelve los diagnósticos; una lista vacía es un archivo que cuadra.

  Recibe lo que devuelve `AnchoFijo.parsear/3` con `Formatos.cnab240/1`, en
  el orden del archivo, con cada registro como `{tipo, mapa}` y una
  `:__traza__` opcional que no se mira.
  """
  @spec validar([Multiregistro.registro()]) :: [Diagnostico.t()]
  def validar(registros) do
    numerados = Enum.with_index(registros, 1)
    lotes = numerados(numerados)

    Enum.concat([
      estructura(numerados),
      Enum.flat_map(lotes, &validar_lote/1),
      numeracion_de_lotes(lotes),
      validar_archivo(numerados, lotes)
    ])
  end

  defp estructura(numerados) do
    {diagnosticos, abierto} = Enum.reduce(numerados, {[], false}, &paso/2)

    sin_cerrar =
      if abierto,
        do: [
          rota(
            nil,
            "un trailer de lote al final del último lote",
            "el fin del archivo con un lote sin cerrar"
          )
        ],
        else: []

    Enum.reverse(diagnosticos) ++ sin_cerrar
  end

  # El acumulado es {diagnósticos al revés, si hay un lote abierto}.
  defp paso({{:header_de_lote, _}, n}, {diagnosticos, true}) do
    {[
       rota(
         n,
         "un trailer de lote antes del siguiente header",
         "un header de lote con el anterior sin cerrar"
       )
       | diagnosticos
     ], true}
  end

  defp paso({{:header_de_lote, _}, _n}, {diagnosticos, false}), do: {diagnosticos, true}

  defp paso({{detalle, _}, n}, {diagnosticos, false}) when detalle in [:segmento_a, :segmento_b] do
    {[
       rota(n, "un header de lote antes de los detalles", "un detalle fuera de un lote")
       | diagnosticos
     ], false}
  end

  defp paso({{:trailer_de_lote, _}, n}, {diagnosticos, false}) do
    {[
       rota(n, "un header de lote antes de su trailer", "un trailer de lote sin header")
       | diagnosticos
     ], false}
  end

  defp paso({{:trailer_de_lote, _}, _n}, {diagnosticos, true}), do: {diagnosticos, false}

  defp paso({{:trailer_de_arquivo, _}, n}, {diagnosticos, true}) do
    {[
       rota(
         n,
         "un trailer de lote antes del trailer de arquivo",
         "un trailer de arquivo con un lote sin cerrar"
       )
       | diagnosticos
     ], false}
  end

  defp paso(_registro, acumulado), do: acumulado

  defp rota(linea, esperado, recibido) do
    Diagnostico.nuevo(
      tipo: :estructura,
      linea: linea,
      esperado: esperado,
      recibido: recibido,
      causa_probable:
        "un archivo CNAB 240 va header de archivo (0), lotes —header (1), detalles (3) y " <>
          "trailer (5)— y trailer de archivo (9)"
    )
  end

  defp validar_lote(lote) do
    Enum.concat([
      segmentos_b_sin_a(lote),
      numero_de_lote(lote),
      numeracion_de_detalles(lote),
      totales_del_lote(lote)
    ])
  end

  defp segmentos_b_sin_a(lote) do
    Enum.map(lote.b_sin_a, fn n ->
      Diagnostico.nuevo(
        tipo: :estructura,
        linea: n,
        esperado: "un segmento A antes del segmento B",
        recibido: "un segmento B sin su segmento A",
        causa_probable: "el segmento B complementa al segmento A que lo precede, en el mismo lote"
      )
    end)
  end

  # Cada detalle y el trailer traen el número del lote del header.
  defp numero_de_lote(%{header: header} = lote) do
    trailer = if lote.trailer, do: [{lote.trailer, lote.linea_trailer}], else: []

    for {registro, n} <- lote.detalhes ++ trailer,
        registro.lote_de_servico != header.lote_de_servico do
      Diagnostico.nuevo(
        tipo: :estructura,
        linea: n,
        campo: :lote_de_servico,
        esperado: "#{header.lote_de_servico}, el lote de su header (línea #{lote.linea})",
        recibido: inspect(registro.lote_de_servico),
        causa_probable: "un registro de otro lote quedó entre los de este, o se numeró mal"
      )
    end
  end

  # G038: los detalles de cada lote se numeran desde 1. Se reporta el
  # primero que se sale de la cuenta: los siguientes se corren con él.
  defp numeracion_de_detalles(lote) do
    lote.detalhes
    |> Enum.with_index(1)
    |> Enum.find(fn {{registro, _n}, esperado} -> registro.numero_do_registro != esperado end)
    |> case do
      nil ->
        []

      {{registro, n}, esperado} ->
        [
          Diagnostico.nuevo(
            tipo: :estructura,
            linea: n,
            campo: :numero_do_registro,
            esperado: "#{esperado}, el siguiente de la secuencia del lote",
            recibido: inspect(registro.numero_do_registro),
            causa_probable:
              "los detalles de cada lote se numeran 1, 2, 3...; falta uno, sobra uno o " <>
                "se reinició la cuenta"
          )
        ]
    end
  end

  defp totales_del_lote(%{trailer: nil}), do: []

  defp totales_del_lote(%{trailer: trailer, linea_trailer: linea} = lote) do
    segmentos_a = Enum.map(lote.pagamentos, & &1.segmento_a)

    [
      control(
        linea,
        :quantidade_de_registros,
        length(lote.detalhes) + 2,
        trailer.quantidade_de_registros,
        "el header, los detalles y el trailer del lote"
      ),
      control(
        linea,
        :somatoria_dos_valores,
        suma(segmentos_a, :valor_do_pagamento, 2),
        trailer.somatoria_dos_valores,
        "la suma de valor_do_pagamento de los segmentos A del lote"
      ),
      control(
        linea,
        :somatoria_quantidade_de_moedas,
        suma(segmentos_a, :quantidade_da_moeda, 5),
        trailer.somatoria_quantidade_de_moedas,
        "la suma de quantidade_da_moeda de los segmentos A del lote"
      )
    ]
    |> Enum.reject(&is_nil/1)
  end

  # G002: el primer lote es 0001 y cada uno el anterior más uno.
  defp numeracion_de_lotes(lotes) do
    lotes
    |> Enum.with_index(1)
    |> Enum.find(fn {lote, esperado} -> lote.header.lote_de_servico != esperado end)
    |> case do
      nil ->
        []

      {lote, esperado} ->
        [
          Diagnostico.nuevo(
            tipo: :estructura,
            linea: lote.linea,
            campo: :lote_de_servico,
            esperado: "#{esperado}, el siguiente lote del archivo",
            recibido: inspect(lote.header.lote_de_servico),
            causa_probable: "los lotes se numeran 0001, 0002...; el número no se repite ni se salta"
          )
        ]
    end
  end

  defp validar_archivo(numerados, lotes) do
    case Enum.find(numerados, &match?({{:trailer_de_arquivo, _}, _}, &1)) do
      nil ->
        []

      {{:trailer_de_arquivo, trailer}, linea} ->
        [
          control(
            linea,
            :quantidade_de_lotes,
            length(lotes),
            trailer.quantidade_de_lotes,
            "los headers de lote del archivo"
          ),
          control(
            linea,
            :quantidade_de_registros,
            length(numerados),
            trailer.quantidade_de_registros,
            "todos los registros del archivo, con su header y su trailer"
          )
        ]
        |> Enum.reject(&is_nil/1)
    end
  end

  # Los valores son {unidades, precision}; la suma también.
  defp suma(registros, campo, precision) do
    registros
    |> Enum.map(fn registro -> registro |> Map.fetch!(campo) |> elem(0) end)
    |> Enum.sum()
    |> then(&{&1, precision})
  end

  defp control(_linea, _campo, calculado, calculado, _de_que), do: nil

  defp control(linea, campo, calculado, declarado, de_que) do
    Diagnostico.nuevo(
      tipo: :control,
      linea: linea,
      campo: campo,
      esperado: "#{inspect(calculado)} en #{inspect(campo)}, #{de_que}",
      recibido: inspect(declarado),
      causa_probable: "el registro de control no cuadra con los registros que resume"
    )
  end
end
