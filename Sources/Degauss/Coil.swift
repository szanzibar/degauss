import Foundation

// The degauss circuit of a CRT: mains through a coil around the tube face, in
// series with a PTC thermistor. The current heats the thermistor, and once it
// passes its switching temperature its resistance climbs and chokes the
// current. A relay then cuts what is left.

// Close enough: the Americas are on 60 Hz, most of the rest of the world on 50.
private let mainsHz: Double = TimeZone.current.identifier.hasPrefix("America/") ? 60 : 50
// How long a cold thermistor passes the full current.
private let fullSeconds = 0.8
// Past switching, the current falls as 1 / (1 + t / chokeSeconds)².
private let chokeSeconds = 0.4
private let relaySeconds = 4.0
// A real thermistor takes 15 minutes. Half a minute keeps a second press weak
// without making anyone wait.
private let coolingSeconds = 30.0

// Temperature above ambient after conducting from cold for this long, where 1
// is the switching temperature.
private func temperatureAfter(_ conducting: Double) -> Double {
  conducting < fullSeconds
    ? conducting / fullSeconds
    : 1 + (chokeSeconds / fullSeconds) * (1 - chokeSeconds / (chokeSeconds + conducting - fullSeconds))
}

private func conductingFor(_ temperature: Double) -> Double {
  temperature < 1
    ? temperature * fullSeconds
    : fullSeconds + chokeSeconds / (1 - (temperature - 1) * fullSeconds / chokeSeconds) - chokeSeconds
}

private var thermistor = (temperature: 0.0, at: 0.0)

struct Cycle {
  let hz: Double
  // Where in the mains cycle the relay closed, in radians.
  let phase: Double
  // When the relay opens again.
  let seconds: Double
  // How long the thermistor had effectively conducted already.
  let warm: Double
  // The mains voltage on this press, as a share of nominal.
  let mains: Double

  // Peak coil current this long after the relay closed, 1 for a cold start.
  func amplitude(_ seconds: Double) -> Double {
    mains / pow(1 + max(0, warm + seconds - fullSeconds) / chokeSeconds, 2)
  }
}

// The share of a full cycle the thermistor would still pass right now.
func coilStrength() -> Double {
  let now = ProcessInfo.processInfo.systemUptime
  let warm = conductingFor(
    thermistor.temperature * exp(-max(0, now - thermistor.at) / coolingSeconds))
  return 1 / pow(1 + max(0, warm - fullSeconds) / chokeSeconds, 2)
}

// Closes the relay. A thermistor still warm from the last cycle starts further
// along its curve, so the cycle is weaker and shorter.
func energize() -> Cycle {
  let now = ProcessInfo.processInfo.systemUptime
  let warm = conductingFor(
    thermistor.temperature * exp(-max(0, now - thermistor.at) / coolingSeconds))
  thermistor = (temperatureAfter(warm + relaySeconds), now + relaySeconds)
  return Cycle(
    hz: mainsHz,
    phase: Double.random(in: 0..<(2 * .pi)),
    seconds: relaySeconds,
    warm: warm,
    // Mains sags and swells by a few percent through the day.
    mains: Double.random(in: 0.94...1.0)
  )
}
