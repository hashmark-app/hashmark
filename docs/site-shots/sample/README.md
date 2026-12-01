# Tidepool

A small Swift library for tide predictions, from a station's harmonic constants to the next high water, offline and in a few microseconds.

## Features

- **Fast**: predicts a year of tides for a station in under 5 ms
- **Offline**: ships 3,000 stations; no network needed
- **Accurate**: within 4 cm of published tables at the reference ports

## How it works

The height of the tide at time $t$ is a sum of harmonic constituents:

$$
h(t) = Z_0 + \sum_{i=1}^{n} f_i H_i \cos\left(\omega_i t + (V_0 + u)_i - \kappa_i\right)
$$

```mermaid
graph LR
  A[Station constants] --> B[Harmonic model]
  B --> C[Heights]
  C --> D[High and low water]
```

## Constituents

| Name | Period (h) | Origin | Typical share |
| :--- | ---: | :--- | ---: |
| M2 | 12.42 | Principal lunar | 55% |
| S2 | 12.00 | Principal solar | 25% |
| K1 | 23.93 | Lunisolar diurnal | 11% |
| O1 | 25.82 | Principal lunar diurnal | 9% |

## Usage

```swift
import Tidepool

let station = try Station(id: "9414290") // San Francisco
let next = station.extremes(after: .now).first!
print("\(next.kind) at \(next.time): \(next.height) m")
```

## Roadmap

- [x] Harmonic predictions
- [x] High and low water
- [ ] Currents
- [ ] Watch app

> [!TIP]
> Predictions assume calm weather: a strong onshore wind can add tens of centimetres.
