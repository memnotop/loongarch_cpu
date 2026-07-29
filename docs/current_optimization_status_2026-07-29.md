# Current optimization status (2026-07-29)

This file is the concise authoritative record for the current delivery path.
Older round logs remain background evidence and must not override the results
below.

## Retained result

- Source: `c04d242` (`offer-allpush-fifo-reg840`), based on EX0 offer/fire
  split `f94a47c`.
- Structure: preserve the frontend same-cycle fetch bypass, always write the
  pushed packets, skip packets consumed in the same cycle through head/count
  accounting, and implement the two eight-entry FIFO banks as registers.
- Local official-image vector:
  `[2359385, 3556451, 12629510, 281804]`, total `18827150` cycles.
- Local dump SHA-256 values:
  - STREAM: `ca65815abf05a182842c2285b8d099301c60944c6a6e8bd127f8530ea2286f96`
  - MATRIX: `ac7b193ab64018a3e91ff1fb0de5417729abe5a1717b0f5f7deab5c21b81d146`
  - CRYPTONIGHT: `402ba01a2840c91e424cf21c926dc3d20a7a3821c837272a32117c321b3caffd`
  - MIXED: `aa7cdab0faf6eac0a72292c3b6224461f9ed988cd3d8bed478f4928fb66dbe2a`
- GitLab Vivado 2019.2 job `13838`: success at 84 MHz, final setup
  `WNS=+0.117 ns`; bitstream generation and artifact upload succeeded.
- Modeled four-test runtime at 84 MHz: `224.133 ms`.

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

A Vivado-strategy-only probe was not pushed because the GitLab protected hook
requires `run_vivado/flow` to match `main`. No compliance bypass was attempted.

## Next gate

Submit job `13838` to all four official labs. Retain it only if every official
memory check passes; otherwise keep job `13267` as the marked valid fallback.
