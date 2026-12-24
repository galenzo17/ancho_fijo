defmodule AnchoFijo.CopybookTest do
  use ExUnit.Case, async: true

  import AnchoFijo.Fixtures, only: [ruta: 1, leer: 1]

  alias AnchoFijo.Copybook
  alias AnchoFijo.Diagnostico
  alias AnchoFijo.Layout

  defp importar!(fuente, opts \\ []) do
    {:ok, definicion, avisos} = Copybook.importar(fuente, opts)
    {definicion, avisos}
  end

  defp campos(fuente, opts \\ []) do
    {definicion, _avisos} = importar!(fuente, opts)
    definicion[:campos]
  end

  defp avisos(fuente) do
    {_definicion, avisos} = importar!(fuente)
    avisos
  end

  describe "el copybook del fixture de mainframe" do
    test "en formato fijo, con secuencia y comentarios, lee el archivo tal como sale" do
      {definicion, []} = importar!(leer("movimiento.cpy"))
      layout = Layout.nuevo!(definicion)
      assert layout.largo == 55

      assert {:ok, [jose, %{cuenta: "0005550001"}], [saldo_en_blanco]} =
               AnchoFijo.parsear(layout, ruta("mainframe_cp037.dat"),
                 terminador: :ninguno,
                 modo: :tolerante
               )

      assert jose == %{
               cuenta: "0001234567",
               titular: "JOSÉ PEÑA",
               fecha: 20_240_115,
               importe: {123_456_789, 2},
               cuotas: 12,
               saldo: {-5_000_000, 2}
             }

      # El copybook no dice que SALDO puede venir en blanco: eso se declara.
      assert %Diagnostico{linea: 2, campo: :saldo} = saldo_en_blanco
    end
  end

  describe "los PIC" do
    test "texto, enteros, decimales y signos" do
      assert [
               [nombre: :a, largo: 3, descripcion: "A PIC XXX"],
               [nombre: :b, largo: 2, descripcion: "B PIC A(2)"],
               [nombre: :c, largo: 5, tipo: :entero, descripcion: "C PIC 9(5)"],
               [nombre: :d, largo: 7, tipo: :decimal, precision: 2, descripcion: "D PIC 9(5)V99"],
               [
                 nombre: :e,
                 largo: 4,
                 tipo: :decimal,
                 precision: 4,
                 signo: :sobreimpreso,
                 descripcion: "E PIC SV9(4)"
               ],
               [
                 nombre: :f,
                 largo: 4,
                 tipo: :entero,
                 signo: :inicial,
                 descripcion: "F PIC S999 SIGN LEADING SEPARATE"
               ],
               [
                 nombre: :g,
                 largo: 4,
                 tipo: :entero,
                 signo: :final,
                 descripcion: "G PIC S999 SIGN TRAILING SEPARATE"
               ],
               [
                 nombre: :h,
                 largo: 3,
                 tipo: :entero,
                 signo: :sobreimpreso,
                 descripcion: "H PIC S999 SIGN TRAILING"
               ]
             ] =
               campos("""
               01 R.
                  05 A PIC XXX.
                  05 B PICTURE IS A(2).
                  05 C PIC 9(5).
                  05 D PIC 9(5)V99.
                  05 E PIC SV9(4).
                  05 F PIC S999 SIGN IS LEADING SEPARATE CHARACTER.
                  05 G PIC S999 TRAILING SEPARATE.
                  05 H PIC S999 SIGN TRAILING.
               """)
    end

    test "empaquetados: el largo en bytes, la precisión y el signo" do
      assert [
               [nombre: :a, largo: 1, tipo: :empaquetado, sin_signo: true, descripcion: _],
               [nombre: :b, largo: 3, tipo: :empaquetado, descripcion: _],
               [nombre: :c, largo: 4, tipo: :empaquetado, precision: 3, descripcion: _]
             ] =
               campos("""
               01 R.
                  05 A PIC 9 COMP-3.
                  05 B PIC S9(4) USAGE COMPUTATIONAL-3.
                  05 C PIC S9(4)V999 PACKED-DECIMAL.
               """)
    end

    test "el USAGE de un grupo vale para sus campos" do
      assert [
               [{:nombre, :a}, {:largo, 2}, {:tipo, :empaquetado} | _],
               [{:nombre, :b}, {:largo, 3}, {:tipo, :empaquetado} | _]
             ] =
               campos("""
               01 R.
                  05 MONTOS COMP-3.
                     10 A PIC S9(3).
                     10 B PIC S9(5).
               """)
    end

    test "un PIC editado es texto, con una advertencia" do
      fuente = """
      01 R.
         05 MONTO PIC ZZ,ZZ9.99-.
         05 FECHA PIC 99/99/9999.
      """

      assert [[{:nombre, :monto}, {:largo, 10} | _], [{:nombre, :fecha}, {:largo, 10} | _]] =
               campos(fuente)

      assert [%{linea: 2, causa_probable: causa}, %{linea: 3}] = avisos(fuente)
      assert causa =~ "se importó como :texto"
    end
  end

  describe "grupos" do
    test "un grupo sin OCCURS se aplana y uno con OCCURS es un :grupo" do
      assert [
               [{:nombre, :cuenta}, {:largo, 10} | _],
               [{:nombre, :rut}, {:largo, 9} | _],
               [
                 nombre: :cuotas,
                 tipo: :grupo,
                 repetir: 12,
                 campos: [
                   [{:nombre, :mes}, {:largo, 2} | _],
                   [{:nombre, :monto}, {:largo, 4}, {:tipo, :empaquetado} | _]
                 ]
               ],
               [
                 nombre: :saldos,
                 tipo: :grupo,
                 repetir: 3,
                 campos: [[{:nombre, :saldos}, {:largo, 7} | _]]
               ]
             ] =
               campos("""
               01 R.
                  05 CLIENTE.
                     10 CUENTA PIC X(10).
                     10 RUT    PIC X(9).
                  05 CUOTAS OCCURS 12 TIMES INDEXED BY I-CUOTA.
                     10 MES   PIC 99.
                     10 MONTO PIC S9(5)V99 COMP-3.
                  05 SALDOS PIC 9(5)V99 OCCURS 3.
               """)
    end

    test "los nombres repetidos al aplanar se numeran, con advertencia salvo los FILLER" do
      fuente = """
      01 R.
         05 ORIGEN.
            10 BANCO PIC 999.
            10 FILLER PIC X.
         05 DESTINO.
            10 BANCO PIC 999.
            10 FILLER PIC X.
      """

      assert [:banco, :filler, :banco_2, :filler_2] = Enum.map(campos(fuente), & &1[:nombre])
      assert [%Diagnostico{campo: :banco_2, gravedad: :advertencia}] = avisos(fuente)
    end
  end

  describe "niveles 88" do
    test "los valores simples son el catálogo, y los nombres van a la descripción" do
      assert [
               [
                 nombre: :estado,
                 largo: 1,
                 en: ["P", "X"],
                 descripcion: "ESTADO PIC X; 88 PAGADO 'P', 88 PENDIENTE 'X'"
               ],
               [nombre: :tipo, largo: 2, tipo: :entero, en: [1, 2, 0], descripcion: _]
             ] =
               campos("""
               01 R.
                  05 ESTADO PIC X.
                     88 PAGADO    VALUE 'P'.
                     88 PENDIENTE VALUE 'X'.
                  05 TIPO PIC 99.
                     88 VALIDOS VALUES ARE 01 02 ZERO.
               """)
    end

    test "un rango no es un catálogo: queda en la descripción, con advertencia" do
      fuente = """
      01 R.
         05 CODIGO PIC 99.
            88 NORMAL VALUE 1 THRU 49.
      """

      assert [
               [
                 nombre: :codigo,
                 largo: 2,
                 tipo: :entero,
                 descripcion: "CODIGO PIC 99; 88 NORMAL 1 THRU 49"
               ]
             ] =
               campos(fuente)

      assert [%{linea: 2, causa_probable: "quedaron en la descripción, sin en:"}] = avisos(fuente)
    end
  end

  describe "lo que no tiene equivalente se reporta con su línea" do
    test "binarios, flotantes y punteros son rellenos de su largo" do
      fuente = """
      01 R.
         05 A PIC S9(4) COMP.
         05 B PIC 9(9) BINARY.
         05 C PIC S9(18) COMP-5.
         05 D COMP-1.
         05 E COMP-2.
         05 F POINTER.
         05 G PIC N(3).
         05 H PIC X.
      """

      assert [
               [nombre: :a, largo: 2, tipo: :relleno],
               [nombre: :b, largo: 4, tipo: :relleno],
               [nombre: :c, largo: 8, tipo: :relleno],
               [nombre: :d, largo: 4, tipo: :relleno],
               [nombre: :e, largo: 8, tipo: :relleno],
               [nombre: :f, largo: 4, tipo: :relleno],
               [nombre: :g, largo: 6, tipo: :relleno],
               [{:nombre, :h}, {:largo, 1} | _]
             ] = campos(fuente)

      avisos = avisos(fuente)
      assert Enum.map(avisos, & &1.linea) == [2, 3, 4, 5, 6, 7, 8]

      assert hd(avisos).causa_probable =~
               "COMP no tiene equivalente; se importó como :relleno de 2 bytes"
    end

    test "REDEFINES deja la primera definición" do
      fuente = """
      01 R.
         05 TIPO PIC X.
         05 DATOS PIC X(10).
         05 CUENTA REDEFINES DATOS.
            10 BANCO PIC 999.
            10 NUMERO PIC 9(7).
         05 FIN PIC X.
      """

      assert [:tipo, :datos, :fin] = Enum.map(campos(fuente), & &1[:nombre])
      assert [%{linea: 4, recibido: "REDEFINES DATOS", causa_probable: causa}] = avisos(fuente)
      assert causa =~ "tipo: :variante"
    end

    test "OCCURS DEPENDING ON se importa con el máximo; SYNC, JUSTIFIED, VALUE y RENAMES avisan" do
      fuente = """
      01 R.
         05 N PIC 99.
         05 ITEMS OCCURS 1 TO 5 TIMES DEPENDING ON N.
            10 ITEM PIC X(3).
         05 B PIC S9(4) SYNC.
         05 C PIC X(5) JUSTIFIED RIGHT.
         05 D PIC X(2) VALUE 'AB'.
      66 OTRO RENAMES C.
      """

      assert [_, [{:nombre, :items}, {:tipo, :grupo}, {:repetir, 5} | _] | _] = campos(fuente)

      assert [3, 5, 6, 7, 8] = fuente |> avisos() |> Enum.map(& &1.linea)
    end

    test "una sentencia que no es una entrada, y una cláusula desconocida" do
      fuente = """
      COPY OTRO.
      01 R.
         05 A PIC X OTRACOSA.
      """

      assert [%{linea: 1}, %{linea: 3, recibido: "la cláusula OTRACOSA"}] = avisos(fuente)
    end
  end

  describe "registros y opciones" do
    test "con varios 01 se importa el primero, o el que se nombre" do
      fuente = """
      01 HEADER.
         05 TIPO PIC X.
      01 DETALLE.
         05 TIPO PIC X.
         05 MONTO PIC 9(5).
      """

      {primero, [aviso]} = importar!(fuente)
      assert primero[:nombre] == "HEADER"
      assert aviso.causa_probable =~ ~s(declare registro: "DETALLE")

      {detalle, []} = importar!(fuente, registro: "detalle", encoding: :latin1)
      assert detalle[:nombre] == "DETALLE"
      assert detalle[:encoding] == :latin1

      assert {:error, [%{recibido: "HEADER, DETALLE"}]} =
               Copybook.importar(fuente, registro: "OTRO")
    end

    test "un texto que no es copybook, o un encoding que no existe" do
      assert {:error, [%{causa_probable: "el archivo no parece un copybook de COBOL"}]} =
               Copybook.importar("hola mundo")

      assert_raise ArgumentError, ~r/:encoding/, fn ->
        Copybook.importar("01 R.", encoding: :ebcdic)
      end
    end

    test "el formato libre admite comentarios *> y sangría, y la última sentencia sin punto" do
      fuente = """
          * un comentario
          01 R.  *> el registro
             05 A PIC X(2). *> dos
             05 B PIC 9
      """

      {definicion, [aviso]} = importar!(fuente)

      assert [[{:nombre, :a}, {:largo, 2} | _], [{:nombre, :b}, {:largo, 1} | _]] =
               definicion[:campos]

      assert aviso.recibido == "la última sentencia no termina en punto"
    end
  end

  describe "casos de borde" do
    test "cláusulas que se leen y se traducen" do
      fuente = """
      01 R IS GLOBAL.
         05 A PIC 9(3) BLANK WHEN ZERO.
         05 B PIC X(3) VALUE ALL "*".
         05 FILLER PIC 9(4) VALUE ZEROS.
         05 FILLER PIC S9(4) COMP-3.
         05 C OCCURS 2 DEPENDING N.
            10 D PIC X.
         05 E PIC S9(3) LEADING.
         05 F PIC 99PP.
         05 G.
         05 H PIC 99 USAGE INDEX.
         05 I PIC 9.
            88 MEDIO VALUE 1.5.
         .
      """

      assert [
               [nombre: :a, largo: 3, tipo: :entero, opcional: true, descripcion: _],
               [nombre: :b, largo: 3, descripcion: _],
               [nombre: :filler, largo: 4, tipo: :relleno, relleno: "0"],
               [nombre: :filler_2, largo: 3, tipo: :relleno],
               [nombre: :c, tipo: :grupo, repetir: 2, campos: _],
               [nombre: :e, largo: 3, tipo: :entero, descripcion: _],
               [nombre: :f, largo: 2, tipo: :relleno],
               [nombre: :h, largo: 2, tipo: :relleno],
               [nombre: :i, largo: 1, tipo: :entero, descripcion: _]
             ] = campos(fuente)

      causas = fuente |> avisos() |> Enum.map(&{&1.linea, &1.recibido})

      assert {3, "VALUE en un campo"} in causas
      assert {6, "OCCURS DEPENDING ON N"} in causas
      assert {8, "SIGN LEADING sin SEPARATE"} in causas
      assert {9, "PIC 99PP"} in causas
      assert {11, "H PIC 99 INDEX"} in causas
      assert {12, "niveles 88 con rangos, figurativas o valores de otro tipo"} in causas
    end

    test "un grupo vacío o un elemental sin PIC se omiten con advertencia" do
      fuente = """
      01 R.
         05 A PIC X.
         05 B.
      """

      assert [[nombre: :a, largo: 1, descripcion: _]] = campos(fuente)
      assert [%{linea: 3, recibido: "un campo elemental sin PIC"}] = avisos(fuente)
    end

    test "una entrada mal formada es un error con su línea" do
      for {fuente, causa} <- [
            {"01 R.\n 05 A PIC.\n", "PIC sin la cadena del picture"},
            {"01 R.\n 05 A USAGE.\n", "USAGE sin el uso"},
            {"01 R.\n 05 A OCCURS VECES.\n", "OCCURS sin la cantidad de repeticiones"}
          ] do
        assert {:error, [%Diagnostico{linea: 2, causa_probable: ^causa}]} =
                 Copybook.importar(fuente)
      end
    end

    test "un layout que no se puede armar es un error" do
      assert {:error, [%Diagnostico{tipo: :layout}]} = Copybook.importar("01 R.\n 05 A PIC X(0).\n")
    end
  end
end
