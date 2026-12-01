 TX — Clause 46 → 49
 ┌──────────────┐  xgmii_txd/txc   ┌────────────────────┐  serdes_tx_data/hdr   ┌──────────────┐
 │ GENERADOR 1  │─────────────────►│    DUT PCS TX      │──────────────────────►│  CHECKER 1   │
 │  XGMII TX    │                  │  enc 64b/66b       │        (tap pasivo)   │   PCS TX     │
 └──────────────┘                  │  scrambler         │                       └──────────────┘
                                   └─────────┬──────────┘
                                             │ SerDes TX stream
                                             ▼
 RX — Clause 49 → 46          ┌────────────────────────────┐
                              │ GENERADOR 2: PCS & SKEW    │  • skew 0..65
                              │  (impairments + stimulus)  │  • header 00/11
                              └─────────────┬──────────────┘  • BT reservado
                                            │ skewed 66b      • control ilegal
                                            ▼
                              ┌────────────────────────────┐   bitslip     ┌──────────────────┐
                              │    SERDES PMA CHANNEL      │◄──────────────│    DUT PCS RX    │
                              │  barrel shifter + loopback │──────────────►│  block lock FSM  │
                              └────────────────────────────┘  serdes_rx_*  │  descr + decoder │
                                                                           └───┬──────────┬───┘
                                                                      xgmii    │          │ status
                                                                               ▼          ▼
                                                                        ┌──────────┐ ┌──────────┐
                                                                        │CHECKER 2 │ │CHECKER 3 │
                                                                        │ XGMII RX │ │ PCS RX   │
                                                                        └──────────┘ └──────────┘