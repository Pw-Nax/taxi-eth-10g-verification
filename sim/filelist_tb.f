# filelist_tb.f — infraestructura del testbench (NO el top de cada test).
# El top se agrega automaticamente segun el test pedido.
#
#   tb/common/        paquetes (XGMII/PCS, PRBS, modelo de referencia)
#   tb/agents/xgmii/  agente TX, monitor RX, legalidad XGMII
#   tb/agents/pcs/    Checker 1/3, PRBS check, Generador 2
#   tb/channel/       modelo PMA (skew + bitslip)
#   tb/env/           entornos (XGMII y PCS/RX)
tb/common/eth_phy_10g_tb_pkg.sv
tb/common/lfsr_prbs_pkg.sv
tb/common/pcs_ref_pkg.sv

tb/agents/pcs/lfsr_prbs_check.sv
tb/agents/pcs/pcs_tx_checker.sv
tb/agents/pcs/pcs_block_lock_checker.sv
tb/agents/xgmii/xgmii_legality_checker.sv
tb/agents/xgmii/xgmii_tx_agent.sv
tb/agents/xgmii/xgmii_rx_agent.sv
tb/generators/pcs_block_gen.sv

tb/channel/pcs_pma_channel.sv
tb/env/pcs_rx_env.sv
