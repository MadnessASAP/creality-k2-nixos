# F021 MCU interconnect (reconstructed)

Base K2 / K2 Combo only. This is a logical schematic, not a connector pinout or a PCB netlist. Port labels are local to each chip: for example, T113 PC1 and main GD32 PC1 are unrelated. Rails, grounds, transceiver part numbers/direction pins, connector numbers and unmarked nets have **not** been verified; do not use this drawing to wire a harness.

```mermaid
flowchart LR
  H["Allwinner T113-i · NixOS"]
  M["Main MCU · GD32F303RET6<br/>CR4FN200338C15 reported"]
  T["Nozzle MCU · GD32F303CBT6<br/>CR1FN200338C15 reported"]
  A["CoreXY drive A"]
  B["CoreXY drive B"]
  Z["Z TMC2208"]
  E["Separate extruder servo drive"]
  C["CFS"]
  BUS["Shared motor/CFS RS-485"]
  ADC["CS1237 + nozzle strain gauge"]
  LIS["LIS2DW accelerometer"]
  BED["Bed SSR + NTC; chamber NTC"]
  HEAD["Nozzle heater + NTC; fans; filament switch"]
  BOT["Optional physical bottom-Z switch"]
  H <-->|"UART2 PC0/PC1 · ttyS2 · 230400; GD32 UART TBD"| M
  H <-->|"UART3 PB6/PB7 · ttyS3 · 230400; GD32 UART TBD"| T
  H <-->|"UART5 PB4/PB5 · ttyS5 · 230400"| BUS
  BUS <--> A
  BUS <--> B
  BUS <--> C
  M <-->|"PB8 / PB7 / PA9 + stall inputs"| A
  M <-->|"PB10 / PB9 / PA8 + stall inputs"| B
  M -->|"PB6 / PB5 / PA10 + PC1 UART"| Z
  M ---|"PC8 / PC4 / PC5"| BED
  BOT -.->|"main PA15, if fitted"| M
  T <-->|"PB13 SCLK / PB14 DOUT"| ADC
  T <-->|"PA4 CS / PA5 SCLK / PA6 MISO / PA7 MOSI"| LIS
  T --- HEAD
  T -->|"PB5 STEP / PB4 DIR / PB2 EN"| E
  T <-.->|"OEM transparent_send; UART & DE nets TBD"| E
  T -.->|"OEM probe only: nozzle PA15 to main PC7"| M
```

Solid lines are documented functional connections, not a claim of direct copper continuity. Dashed lines are optional/OEM-only or have unresolved physical details. The main PA15 bottom switch is distinct from **nozzle** PA15 (OEM contact output).

| Interface | Pin assignment and evidence |
| --- | --- |
| Host UARTs | T113 pin groups and baud are from the [board DTS](https://github.com/MadnessASAP/creality-k2-nixos/blob/23d809ca50946004bb562ed54f5359c9bfd66426/dts/sun8i-t113s-creality-k2.dts#L240-L319) and [live F021 config](https://github.com/night-gnida/k2-vanilla-public/blob/main/docs/stock-live-printer.cfg#L1-L32). Linux UART numbering is **not** the GD32 peripheral number. |
| Main board | [Creality F021 reference](https://github.com/CrealityOfficial/K2_Series_Klipper/blob/main/config/F021_CR0CN200400C10/printer.cfg) and live F021 config agree on step/dir/enable, Z driver, bed and chamber nets. The vendor reference has a stale F008 header; the reported parts are corroborated by the live config, not by inspection of this machine. |
| Motion stop | PB11/PB12 are the two servo stall inputs, not evidence of conventional mechanical XY switches. The axis naming differs between Jacob's seed and the factory file; both CoreXY motors move during each Cartesian home. Keep the matching drive-init/stall mapping as a set and verify both axes. |
| Toolhead board | Hotend PB8 (heater), PA0 (NTC); PB7/PA12 (heatbreak PWM/tach); inverted PB15/PB6/PC13 (part fan PWM/enable/tach); nozzle PA11 (filament). Corroborated by [F021 seed](https://github.com/Jacob10383/kalico/blob/3f30133afce41d6a3f47af4a41db6fd4ae6ac442/config/k2-base/printer.cfg#L211-L377) and [toolboard documentation with C15/C16 distinction](https://github.com/Buddman69/printer-schematics/tree/main/Creality/K2-Series/Toolhead/CR1FN200338). |
| Load cell | [Jacob's driver](https://github.com/Jacob10383/kalico/blob/caae0773353d0bdd4867f0e4852db929c8b474d2/klippy/extras/prtouch.py#L181-L205) configures nozzle PB13/PB14 in SCLK/DOUT order. [OpenKlipper's trace](https://github.com/grant0013/K2-OpenKlipper/blob/main/docs/PRTOUCH.md#active-v62-path) documents the OEM PA15 → PC7 stop. Native Kalico stops main-MCU Z through its MCU trigger synchronization instead; do not configure this OEM wire as the native probe. |
| Bottom optical switch | Main PA15 on variants with the sensor. [OpenKlipper reports an F021 without it](https://github.com/grant0013/K2-OpenKlipper/commit/3477388ee346a84d1a6d498bc494001eff6d3f67); do not infer the hardware from F021 alone. The candidate config does not use it. |
| Closed-loop drives and CFS | [Motor protocol notes](https://github.com/grant0013/K2-OpenKlipper/blob/main/docs/MOTOR-CONTROLLER.md) document separate X/Y and E buses, step/dir-level address selection during wake, and stall-mode control. CFS shares host ttyS5 with X/Y; E is reached through the nozzle MCU's separate bridge, not via ttyS5. E addresses vary with wake state/implementation; don't hard-code a vendor address without verification. |

## Outstanding electrical checks

- Obtain **both** stock Identify dictionaries on the exact F021, including `RESERVE_PINS_serial` if present, or trace the MCU-side host UART pins. Don't infer USART1 on the main from generic GD32 defaults: main PA9/PA10 already control drive enables. Don't choose nozzle PA11/PA12 USB: those pins are used for filament/tach. Verify oscillator and app offset/recovery separately for each board.
- Confirm toolhead servo transceiver USART pins, DE/RE ownership and polarity, and whether it can be addressed independently of the stock bridge. Preserve motor firmware and calibration.
- Check thermistor divider/curve on the actual unit before heat. The two nominal bed profiles discussed for the K2 are close in normal use; that does not resolve the distinct nozzle curves seen in published F021 configurations.
