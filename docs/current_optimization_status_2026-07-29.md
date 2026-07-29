# Current optimization status (2026-07-29)

This file is the concise authoritative record for the current delivery path.
Older round logs remain background evidence and must not override the results
below.

## Retained result

- Source: `c5f29dd` (`w2r-b2b-base840`), based on `c04d242` and EX0
  offer/fire split `f94a47c`.
- Structure: preserve the frontend same-cycle fetch bypass, always write the
  pushed packets, skip packets consumed in the same cycle through head/count
  accounting, and implement the two eight-entry FIFO banks as registers.
  ExtRAM now hands a completed write directly to a waiting read, keeps WE#
  asserted for consecutive writes, and preloads the BaseRAM address while its
  bus is idle. These changes remove idle bubbles and shorten the IOB address
  control cones without changing the response protocol.
- Local official-image vector:
  `[2359385, 3550394, 12606311, 276194]`, total `18792284` cycles.
- Local dump SHA-256 values:
  - STREAM: `ca65815abf05a182842c2285b8d099301c60944c6a6e8bd127f8530ea2286f96`
  - MATRIX: `ac7b193ab64018a3e91ff1fb0de5417729abe5a1717b0f5f7deab5c21b81d146`
  - CRYPTONIGHT: `402ba01a2840c91e424cf21c926dc3d20a7a3821c837272a32117c321b3caffd`
  - MIXED: `aa7cdab0faf6eac0a72292c3b6224461f9ed988cd3d8bed478f4928fb66dbe2a`
- GitLab Vivado 2019.2 job `13916`: success at 84 MHz, final setup
  `WNS=+0.007 ns`, hold `WHS=+0.060 ns`; bitstream generation and artifact
  upload succeeded.
- Modeled four-test runtime at 84 MHz: `223.718 ms`.
- Official submissions from job `13916` all passed and are marked final:
  MATRIX `50773` (`42 ms`), STREAM `50783` (`28 ms`), CRYPTONIGHT `50786`
  (`150 ms`), and MIXED `50787` (`3 ms`).

## Safety baseline

GitLab job `13267` (`aaa8df5`, 82 MHz) remains the board-proven fallback.
The repeated official results are correct at MATRIX `43 ms`, STREAM `29 ms`,
CRYPTONIGHT `154 ms`, and MIXED `3 ms`, totaling `229 ms`.

## Rejected probes

| Probe | Correctness / cycles | Final GitLab WNS | Decision |
| --- | --- | ---: | --- |
| EX0 offer/fire at 84 MHz (`f94a47c`) | exact retained vector | `-0.062 ns` | timing fail |
| Incorrect 83.6 MHz XCI | clock became 109.5 MHz | `-2.957 ns` | invalid probe |
| Corrected 83.6 MHz XCI (`cefc422`) | unchanged RTL | `-0.159 ns` | timing fail |
| Frontend every-push (`f9406fe`) | hashes pass, +10421 cycles | `-0.402 ns` | timing and IPC loss |
| Bypass-preserving all-push (`4101330`) | exact retained vector | `-0.658 ns` | physical regression |
| Both FIFO banks as registers (`742dfe8`) | exact retained vector | `-0.622 ns` | physical regression |
| ExtRAM write-to-read (`7c958eb`) | exact hashes, total `18798752` | `-0.003 ns` | near miss; BaseRAM path remained |
| ExtRAM consecutive writes (`f427fba`) | exact hashes, total `18792284` | `-0.151 ns` | timing fail without BaseRAM preload |

A Vivado-strategy-only probe was not pushed because the GitLab protected hook
requires `run_vivado/flow` to match `main`. No compliance bypass was attempted.

## Current gate

The `c5f29dd` bitstream is the current marked-valid delivery. The older
`13838` four-lab result and job `13267` remain reproducible fallbacks; no
unverified candidate supersedes the marked submissions above.
