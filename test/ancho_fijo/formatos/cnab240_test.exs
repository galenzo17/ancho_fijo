defmodule AnchoFijo.Formatos.Cnab240Test do
  use ExUnit.Case, async: true

  import AnchoFijo.Fixtures, only: [ruta: 1, leer: 1]

  alias AnchoFijo.Diagnostico
  alias AnchoFijo.Formatos
  alias AnchoFijo.Formatos.Cnab240

  # El fixture, línea por línea: 1 header de arquivo; lote 1 de crédito en
  # cuenta: 2 header, 3 A, 4 B, 5 A, 6 B, 7 trailer; lote 2 de TED: 8 header,
  # 9 A, 10 trailer; 11 trailer de arquivo.
  @fixture "cnab240_pagamentos.txt"

  describe "el fixture, de punta a punta" do
    test "se lee con el multiregistro, cuadra y se arma en lotes" do
      assert {:ok, registros, []} = AnchoFijo.parsear(Formatos.cnab240(), ruta(@fixture))

      assert Enum.map(registros, &elem(&1, 0)) == [
               :header_de_arquivo,
               :header_de_lote,
               :segmento_a,
               :segmento_b,
               :segmento_a,
               :segmento_b,
               :trailer_de_lote,
               :header_de_lote,
               :segmento_a,
               :trailer_de_lote,
               :trailer_de_arquivo
             ]

      assert Cnab240.validar(registros) == []

      assert [credito, ted] = Cnab240.lotes(registros)
      assert credito.header.forma_de_lancamento == "01"
      assert ted.header.forma_de_lancamento == "41"
      assert [ana, joao] = credito.pagamentos
      assert ana.segmento_a.nome_do_favorecido == "ANA SOUZA FICTICIA"
      assert ana.segmento_a.valor_do_pagamento == {150_000, 2}
      assert ana.segmento_a.data_do_pagamento == ~D[2024-01-16]
      assert [%{numero_de_inscricao: "00012345678909", tipo_de_inscricao: "1"}] = ana.segmento_b
      assert joao.segmento_a.agencia_do_favorecido == "02020"
      assert credito.trailer.somatoria_dos_valores == {2_495_678, 2}

      assert [%{segmento_a: %{valor_do_pagamento: {99, 2}}, segmento_b: []}] = ted.pagamentos
      assert ted.trailer.quantidade_de_registros == 3
    end

    test "el CNPJ alfanumérico se lee como texto, y la data real en ceros es nil" do
      {:ok, [{:header_de_arquivo, header}, {:header_de_lote, lote}, {:segmento_a, a} | _], []} =
        AnchoFijo.parsear(Formatos.cnab240(), ruta(@fixture))

      assert header.numero_de_inscricao == "12ABC34501DE35"
      assert lote.numero_de_inscricao == "12ABC34501DE35"
      assert header.data_de_geracao == ~D[2024-01-15]
      assert header.hora_de_geracao == ~T[09:30:15]
      assert a.data_real == nil
      assert a.valor_real == {0, 2}
    end

    test "un CNPJ numérico conserva los ceros a la izquierda" do
      contenido = String.replace(leer(@fixture), "12ABC34501DE35", "01234567000110")

      assert {:ok, [{:header_de_arquivo, header} | _], []} =
               AnchoFijo.parsear(Formatos.cnab240(), contenido)

      assert header.numero_de_inscricao == "01234567000110"
    end

    test "en el stream también, y la identidad es banco, convenio y NSA" do
      resultados = Formatos.cnab240() |> AnchoFijo.stream(ruta(@fixture)) |> Enum.to_list()
      assert length(resultados) == 11
      assert Enum.all?(resultados, &match?({:ok, _, _}, &1))

      assert {:ok, identidad} = AnchoFijo.identidad(Formatos.cnab240(), ruta(@fixture))

      assert identidad.declarada == %{
               codigo_do_banco: "999",
               codigo_do_convenio: "CONVENIO FICT 001",
               numero_sequencial_do_arquivo: 42
             }
    end

    test "cada registro mide 240 y el archivo hace el viaje de ida y vuelta con CRLF" do
      contenido = leer(@fixture)
      lineas = String.split(contenido, "\r\n", trim: true)
      assert length(lineas) == 11
      for linea <- lineas, do: assert(byte_size(linea) == 240)

      {:ok, registros, []} = AnchoFijo.parsear(Formatos.cnab240(), contenido)

      assert {:ok, ^contenido, []} =
               AnchoFijo.escribir(Formatos.cnab240(), registros, terminador: :crlf)
    end
  end

  describe "el discriminador compuesto" do
    test "un segmento que este módulo no trae es un diagnóstico de estructura" do
      # La posición 14 de la línea 4, un segmento B: cada línea mide 240 más el CRLF.
      {antes, <<"B", despues::binary>>} = :erlang.split_binary(leer(@fixture), 3 * 242 + 13)
      contenido = antes <> "J" <> despues

      assert {:ok, _registros, diagnosticos} =
               AnchoFijo.parsear(Formatos.cnab240(), contenido, modo: :tolerante)

      assert Enum.any?(diagnosticos, &(&1.tipo == :estructura and &1.linea == 4))
    end

    test "un tipo de inscripción fuera del dominio G005 no pasa" do
      # La posición 18 del header de arquivo.
      {antes, <<"2", despues::binary>>} = :erlang.split_binary(leer(@fixture), 17)

      assert {:ok, _registros, [%Diagnostico{linea: 1, campo: :tipo_de_inscricao}]} =
               AnchoFijo.parsear(Formatos.cnab240(), antes <> "7" <> despues, modo: :tolerante)
    end
  end

  describe "validar/1 sobre un archivo alterado" do
    defp alterado(fun) do
      {:ok, registros, []} = AnchoFijo.parsear(Formatos.cnab240(), ruta(@fixture))
      registros |> fun.() |> Cnab240.validar()
    end

    defp cambiar(registros, tipo, campo, fun, cual \\ 0) do
      {registros, _} =
        Enum.map_reduce(registros, 0, fn
          {^tipo, r}, ^cual -> {{tipo, Map.update!(r, campo, fun)}, cual + 1}
          {^tipo, r}, n -> {{tipo, r}, n + 1}
          otro, n -> {otro, n}
        end)

      registros
    end

    defp sin_linea(registros, linea), do: List.delete_at(registros, linea - 1)

    test "un valor alterado no cuadra con la somatoria del trailer de lote" do
      assert [%Diagnostico{tipo: :control, campo: :somatoria_dos_valores, linea: 7} = d] =
               alterado(&cambiar(&1, :segmento_a, :valor_do_pagamento, fn {c, 2} -> {c + 1, 2} end))

      assert d.esperado =~ "{2495679, 2} en :somatoria_dos_valores"
      assert d.recibido == "{2495678, 2}"
    end

    test "las cantidades de moneda también se suman" do
      assert [%Diagnostico{campo: :somatoria_quantidade_de_moedas, linea: 10}] =
               alterado(
                 &cambiar(&1, :segmento_a, :quantidade_da_moeda, fn {_, 5} -> {150_000, 5} end, 2)
               )
    end

    test "los trailers cuentan registros y lotes" do
      assert [%Diagnostico{tipo: :control, campo: :quantidade_de_registros, linea: 7} = d] =
               alterado(&cambiar(&1, :trailer_de_lote, :quantidade_de_registros, fn _ -> 5 end))

      assert d.esperado =~ "6 en :quantidade_de_registros, el header, los detalles y el trailer"

      assert [
               %Diagnostico{campo: :quantidade_de_lotes, linea: 11},
               %Diagnostico{campo: :quantidade_de_registros, linea: 11}
             ] =
               alterado(fn registros ->
                 registros
                 |> cambiar(:trailer_de_arquivo, :quantidade_de_lotes, fn _ -> 3 end)
                 |> cambiar(:trailer_de_arquivo, :quantidade_de_registros, fn _ -> 12 end)
               end)
    end

    test "un segmento B que falta descuadra la secuencia y los totales" do
      diagnosticos = alterado(&sin_linea(&1, 4))

      assert [
               {:estructura, :numero_do_registro, 4},
               {:control, :quantidade_de_registros, 6},
               {:control, :quantidade_de_registros, 10}
             ] = Enum.map(diagnosticos, &{&1.tipo, &1.campo, &1.linea})

      assert hd(diagnosticos).esperado =~ "2, el siguiente de la secuencia"
      assert hd(diagnosticos).recibido == "3"
    end

    test "un segmento B sin su segmento A" do
      diagnosticos = alterado(&sin_linea(&1, 3))

      assert %Diagnostico{tipo: :estructura, linea: 3, recibido: "un segmento B sin su segmento A"} =
               hd(diagnosticos)

      assert Enum.any?(diagnosticos, &(&1.campo == :somatoria_dos_valores))
    end

    test "un registro con el número de otro lote" do
      assert [%Diagnostico{tipo: :estructura, campo: :lote_de_servico, linea: 9} = d] =
               alterado(&cambiar(&1, :segmento_a, :lote_de_servico, fn _ -> 3 end, 2))

      assert d.esperado =~ "2, el lote de su header (línea 8)"
    end

    test "los lotes se numeran desde 0001 sin saltos" do
      renumerado = fn registros ->
        Enum.map(registros, fn
          {tipo, %{lote_de_servico: 2} = r} -> {tipo, %{r | lote_de_servico: 3}}
          otro -> otro
        end)
      end

      assert [%Diagnostico{tipo: :estructura, campo: :lote_de_servico, linea: 8} = d] =
               alterado(renumerado)

      assert d.esperado =~ "2, el siguiente lote"
    end

    test "la estructura: detalles sin lote, un lote sin cerrar, un header con el anterior abierto" do
      sin_header = alterado(&sin_linea(&1, 2))

      assert Enum.filter(sin_header, &(&1.recibido == "un detalle fuera de un lote"))
             |> Enum.map(& &1.linea) == [2, 3, 4, 5]

      assert Enum.any?(
               sin_header,
               &(&1.recibido == "un trailer de lote sin header" and &1.linea == 6)
             )

      sin_trailer = alterado(&sin_linea(&1, 10))

      assert Enum.any?(
               sin_trailer,
               &(&1.recibido == "un trailer de arquivo con un lote sin cerrar" and &1.linea == 10)
             )

      sin_primer_trailer = alterado(&sin_linea(&1, 7))

      assert Enum.any?(
               sin_primer_trailer,
               &(&1.recibido == "un header de lote con el anterior sin cerrar" and &1.linea == 7)
             )

      truncado = alterado(&Enum.take(&1, 9))

      assert %Diagnostico{linea: nil, recibido: "el fin del archivo con un lote sin cerrar"} =
               List.last(truncado)
    end

    test "lo que no es un registro de lote no molesta, y la traza se ignora" do
      {:ok, registros, []} = AnchoFijo.parsear(Formatos.cnab240(), ruta(@fixture), traza: true)
      assert Cnab240.validar(registros) == []
      assert length(Cnab240.lotes(registros)) == 2
    end
  end

  describe "catálogo" do
    test "la vigencia 10.11 está, con su fuente, y la 11.0 preliminar no" do
      assert Formatos.catalogo().cnab240.vigencias == ["10.11"]
      assert Formatos.catalogo().cnab240.fuente =~ "FEBRABAN"
      assert Formatos.catalogo().cnab240.fuente =~ "11.0"
      assert_raise ArgumentError, fn -> Formatos.cnab240(vigencia: "11.0") end
    end
  end
end
