//------------------------------------------------------------------------------
// env.sv : builds and starts all verification components
// Author : Ethan
//
//            +-------------+      APB       +-----------+   SPI pins   +-----------+
//   test --> | apb_driver  | -------------> |    DUT    | <----------> | spi_slave |
//            +-------------+                +-----------+              +-----------+
//                  apb_monitor ---+                  +--- spi_monitor
//                                 v                  v
//                               scoreboard  +  coverage
//------------------------------------------------------------------------------
class env;
  apb_driver  drv;
  apb_monitor amon;
  spi_slave   slv;
  spi_monitor smon;
  scoreboard  sb;
  coverage    cov;

  function new(virtual apb_if.DRV  apb_drv_vif,
               virtual apb_if.MON  apb_mon_vif,
               virtual spi_if.SLAVE spi_slv_vif,
               virtual spi_if.MON   spi_mon_vif);
    sb   = new();
    cov  = new();
    drv  = new(apb_drv_vif);
    amon = new(apb_mon_vif, sb, cov);
    slv  = new(spi_slv_vif, sb);
    smon = new(spi_mon_vif, sb, cov);
  endfunction

  task start();
    fork
      amon.run();
      slv.run();
      smon.run();
    join_none
  endtask

  function int total_errors();
    return sb.errors;   // monitor errors are added to sb.errors
  endfunction

  function void report();
    sb.report();
    cov.report();
  endfunction
endclass : env
