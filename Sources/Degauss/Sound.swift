import AVFoundation

// What the coil's field does to the monitor itself. Steel pulls together as
// the square of the field, whichever way it points, so the shield and the mask
// are tugged twice per mains cycle: a thump when the current comes on, then a
// hum at twice the mains that fades with it. The relay clacks shut at the
// start and drops out at the end.

private struct Part {
  let hz: Double
  let fadeSeconds: Double
  let loudness: Double
}

// The parts that ring. The hum's harmonics for 50 and 60 Hz mains fall either
// side of 110, 220, 330 and 450 Hz, so both are as loud.
private let chassis = [
  Part(hz: 70, fadeSeconds: 0.05, loudness: 0.6),
  Part(hz: 110, fadeSeconds: 0.008, loudness: 0.6),
  Part(hz: 220, fadeSeconds: 0.008, loudness: 1.2),
  Part(hz: 330, fadeSeconds: 0.006, loudness: 1),
  Part(hz: 450, fadeSeconds: 0.005, loudness: 0.8),
]
private let relay = [
  Part(hz: 260, fadeSeconds: 0.015, loudness: 0.5),
  Part(hz: 1900, fadeSeconds: 0.004, loudness: 1),
  Part(hz: 3400, fadeSeconds: 0.002, loudness: 0.6),
]
private let volume = 0.7

// One part, as a function from the force on it to the sound it makes, sample
// by sample. `detune` shifts its pitch a little, as a different monitor would.
private func ringing(_ part: Part, _ sampleRate: Double, detune: Double) -> (Double) -> Double {
  let damping = exp(-1 / (part.fadeSeconds * sampleRate))
  let turn = 2 * damping * cos(2 * .pi * part.hz * detune / sampleRate)
  var (force1, force2, sound1, sound2) = (0.0, 0.0, 0.0, 0.0)
  return { force in
    let sound =
      part.loudness * (1 - damping) * (force - force2) + turn * sound1 - damping * damping * sound2
    (force2, force1, sound2, sound1) = (force1, force, sound1, sound)
    return sound
  }
}

func synthesize(_ cycle: Cycle, sampleRate: Double) -> [Float] {
  let chassisParts = chassis.map { ringing($0, sampleRate, detune: .random(in: 0.985...1.015)) }
  let relayParts = relay.map { ringing($0, sampleRate, detune: .random(in: 0.97...1.03)) }
  let opens = Int(cycle.seconds * sampleRate)
  // The contacts bounce for a few milliseconds as the relay closes.
  let bounce = { Int((0.002 + 0.003 * Double.random(in: 0..<1)) * sampleRate) }
  let second = bounce()
  let strikes = [0: 1.0, second: 0.6, second + bounce(): 0.36, opens: 0.5]

  return (0..<(opens + Int((0.2 * sampleRate).rounded(.up)))).map { sample in
    let seconds = Double(sample) / sampleRate
    let current =
      sample < opens
      ? cycle.amplitude(seconds) * sin(2 * .pi * cycle.hz * seconds + cycle.phase)
      : 0
    // The steel saturates at full current, which is what makes it buzz.
    let pull = pow(tanh(3 * current), 2)
    let strike = (strikes[sample] ?? 0) * sampleRate / 1700
    return Float(
      volume
        * (chassisParts.reduce(0) { $0 + $1(pull) } + relayParts.reduce(0) { $0 + $1(strike) }))
  }
}

private let engine = AVAudioEngine()
private let player = AVAudioPlayerNode()

// Synthesizes the cycle's sound and returns what starts it.
func hum(_ cycle: Cycle) -> () -> Void {
  let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
  if !engine.isRunning {
    engine.attach(player)
    engine.connect(player, to: engine.mainMixerNode, format: format)
    try? engine.start()
  }
  let sound = synthesize(cycle, sampleRate: format.sampleRate)
  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sound.count))!
  buffer.frameLength = buffer.frameCapacity
  sound.withUnsafeBufferPointer {
    buffer.floatChannelData![0].update(from: $0.baseAddress!, count: sound.count)
  }
  return {
    player.scheduleBuffer(buffer, at: nil, options: .interrupts)
    player.play()
  }
}
