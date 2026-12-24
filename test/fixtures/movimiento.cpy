000100*----------------------------------------------------------------*
000200* MOVIMIENTOS DEL MAINFRAME: RECFM=F, LRECL=55, EBCDIC IBM 037.   *
000300* DESCRIBE test/fixtures/mainframe_cp037.dat.                     *
000400*----------------------------------------------------------------*
000500 01  MOVIMIENTO.                                                  MOV00010
000600     05  CUENTA                  PIC X(10).                       MOV00020
000700     05  TITULAR                 PIC X(20).                       MOV00030
000800     05  FECHA                   PIC 9(8).                        MOV00040
000900     05  IMPORTE                 PIC S9(9)V99 COMP-3.             MOV00050
001000     05  CUOTAS                  PIC S9(3).                       MOV00060
001100     05  SALDO                   PIC S9(5)V99                     MOV00070
001200                                 USAGE IS PACKED-DECIMAL.         MOV00080
001300     05  FILLER                  PIC X(4).                        MOV00090
