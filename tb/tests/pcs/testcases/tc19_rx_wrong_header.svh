// --------------------- tc19_rx_wrong_header.svh ---------------------
// CSV: TC19 / rx_wrong_header / TC19_pcs_rx_wrong_header_category
//
// Redundante con TC16: cambiar el header de un bloque de datos por uno de
// control y forzar el primer byte descrambleado a 0x00 termina produciendo el
// mismo sintoma (BT reservado 0x00) que TC16. Se mantiene como alias.
// ---------------------
task automatic tc19_rx_wrong_header();
  $display("[TESTPLAN] TC19 rx_wrong_header: alias de TC16 (header de control con BT 0x00)");
  tc16_rx_reserved_block();
endtask
