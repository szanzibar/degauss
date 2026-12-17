import AppKit
import CoreMedia
import Metal
import QuartzCore
import ScreenCaptureKit

// What the coil's field does to the picture.
//
// The field turns the beams around the axis of the tube, further next to the
// coil at the rim than in the middle, and near the rim it also pulls them
// towards the axis: the picture twists into a slight spiral. The tube paints a
// frame top to bottom while the mains keeps alternating, so each scanline is
// pushed by the current at the moment it is drawn, and the edges turn wavy.
//
// The field also moves the beams off their own phosphor stripes, a whole
// stripe every few scanlines. A beam between two of its stripes dims, and the
// three beams take turns, which shows as fine rainbow bands.
//
// The live screen comes in through ScreenCaptureKit, minus this app's own
// windows, and a borderless window over each display draws it through the
// field. The push matches Connect's degauss button. The bands are stronger
// than Connect's, which Steven preferred.

private let refreshHz = 75.0
// These are picked by eye from a photo of a Trinitron.
// How far the corners move at full current, as a share of the diagonal.
private let reach: Float = 0.07
// How far the middle of the picture turns, as a share of the turn at the rim.
private let middle: Float = 0.5
// How far the push has turned from around the axis to towards it in the
// corners, in radians.
private let spiral: Float = 0.6
// How many stripes the beams are off at the top of the screen at full current.
private let stripes: Float = 28
// How much a beam between two of its stripes dims.
private let dim: Float = 0.5
// The coil sits off the axis, so part of its field pushes every beam the same
// way. As a share of the push at the top of the screen.
private let uniform: Float = 0.5

private let shader = """
  #include <metal_stdlib>
  using namespace metal;

  struct Field {
    float2 size;
    float current;
    float angle;
    float perFrame;
    float reach;
    float middle;
    float spiral;
    float stripes;
    float dim;
    float uniform;
  };

  vertex float4 fill(uint id [[vertex_id]]) {
    float2 corner = float2((id << 1) & 2, id & 2);
    return float4(corner * 2 - 1, 0, 1);
  }

  fragment float4 tube(float4 at [[position]],
                       texture2d<float> picture [[texture(0)]],
                       constant Field &field [[buffer(0)]]) {
    float2 pixel = at.xy;
    float2 size = field.size;
    // The share of the current this scanline sees.
    float wave = field.current * sin(field.angle + field.perFrame * pixel.y / size.y);

    // The push on this beam per unit of coil current, sideways and down, as a
    // share of the push in the corners, which are 1 from the axis.
    float2 rim = (pixel - size / 2) / (length(size) / 2);
    float fromAxis = dot(rim, rim);
    float strength = field.middle + (1 - field.middle) * fromAxis;
    float turn = field.spiral * fromAxis;
    float2 push = strength * float2(rim.x * sin(turn) - rim.y * cos(turn),
                                    rim.y * sin(turn) + rim.x * cos(turn));
    float2 from = pixel + field.reach * wave * push;
    // The tube is dark where the picture has moved away.
    constexpr sampler linear(filter::linear, address::clamp_to_zero);
    float3 color = picture.sample(linear, from / size).rgb;

    // How far off its stripes a beam lands, 1 at the top of the screen at
    // full current: the field moves it sideways by its height above the
    // axis, and further towards the rim. Each scanline sees the current at a
    // different moment, so even the uniform push bands the middle.
    float2 face = float2((pixel.x / size.x - 0.5) * size.x / size.y, pixel.y / size.y - 0.5);
    float off = field.stripes * wave * (field.uniform - 2 * face.y * (1 + dot(face, face)));
    // The beams are a third of the way to the next stripe apart. Less than a
    // stripe off, they still mostly land on their own.
    float3 step = off + float3(2.0 / 3, 1.0 / 3, 0);
    float3 dims = min(1.0, abs(off)) * field.dim * (1 - cos(2 * M_PI_F * step)) / 2;
    // A beam that misses its stripes only dims what the picture lights.
    return float4(color * (1 - dims), 1);
  }
  """

private struct Field {
  var size: SIMD2<Float>
  var current: Float
  var angle: Float
  var perFrame: Float
  var reach: Float
  var middle: Float
  var spiral: Float
  var stripes: Float
  var dim: Float
  var uniform: Float
}

private let device = MTLCreateSystemDefaultDevice()!
private let queue = device.makeCommandQueue()!
private let pipeline: MTLRenderPipelineState = {
  let library = try! device.makeLibrary(source: shader, options: nil)
  let description = MTLRenderPipelineDescriptor()
  description.vertexFunction = library.makeFunction(name: "fill")
  description.fragmentFunction = library.makeFunction(name: "tube")
  description.colorAttachments[0].pixelFormat = .bgra8Unorm
  return try! device.makeRenderPipelineState(descriptor: description)
}()
private let textures: CVMetalTextureCache = {
  var cache: CVMetalTextureCache?
  CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
  return cache!
}()

// One display: its live picture and the window that draws it through the
// field.
final class Tube: NSObject, SCStreamOutput {
  private let screen: NSScreen
  private var stream: SCStream?
  private let window: NSWindow
  private let layer = CAMetalLayer()
  private let lock = NSLock()
  private var latest: CVMetalTexture?
  private var cycle: Cycle?
  private var closed = 0.0
  private var link: CADisplayLink?
  private var firstFrame: CheckedContinuation<Void, Never>?

  init(screen: NSScreen) {
    self.screen = screen
    let scale = screen.backingScaleFactor
    window = NSWindow(
      contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.level = .screenSaver
    window.isOpaque = false
    window.backgroundColor = .clear
    window.hasShadow = false
    window.ignoresMouseEvents = true
    window.isReleasedWhenClosed = false
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    window.setFrame(screen.frame, display: false)

    layer.device = device
    layer.pixelFormat = .bgra8Unorm
    layer.colorspace = CGColorSpace(name: CGColorSpace.displayP3)
    layer.framebufferOnly = true
    layer.isOpaque = false
    layer.contentsScale = scale
    layer.drawableSize = CGSize(width: screen.frame.width * scale, height: screen.frame.height * scale)
    let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
    view.wantsLayer = true
    view.layer = layer
    window.contentView = view
    super.init()
    // Compiling the shader and putting a window on screen take a few tenths of
    // a second, so both happen before the relay closes. The window stays clear
    // until the first paint.
    _ = pipeline
    window.orderFrontRegardless()
  }

  // Starts capturing this display, without `excluding`, and returns once the
  // first picture is in.
  func warmUp(_ content: SCShareableContent, excluding: [SCRunningApplication]) async throws {
    let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    guard let display = content.displays.first(where: { $0.displayID == id }) else { return }
    let configuration = SCStreamConfiguration()
    configuration.width = Int(layer.drawableSize.width)
    configuration.height = Int(layer.drawableSize.height)
    configuration.pixelFormat = kCVPixelFormatType_32BGRA
    configuration.colorSpaceName = CGColorSpace.displayP3
    configuration.showsCursor = false
    configuration.minimumFrameInterval = CMTime(value: 1, timescale: 120)
    configuration.queueDepth = 4
    let stream = SCStream(
      filter: SCContentFilter(display: display, excludingApplications: excluding, exceptingWindows: []),
      configuration: configuration, delegate: nil)
    try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: .global(qos: .userInteractive))
    self.stream = stream
    try await stream.startCapture()
    await withCheckedContinuation { continuation in
      lock.lock()
      if latest != nil {
        lock.unlock()
        continuation.resume()
      } else {
        firstFrame = continuation
        lock.unlock()
      }
    }
  }

  func degauss(_ cycle: Cycle, closed: Double) {
    guard stream != nil else { return }
    self.cycle = cycle
    self.closed = closed
    let link = window.contentView!.displayLink(target: self, selector: #selector(paint))
    link.add(to: .main, forMode: .common)
    self.link = link
    paint()
  }

  func stop() {
    link?.invalidate()
    link = nil
    window.orderOut(nil)
    stream?.stopCapture { _ in }
  }

  func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
    // Frames where nothing changed carry no picture; keep the last one.
    guard
      let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false)
        as? [[SCStreamFrameInfo: Any]],
      let status = attachments.first?[.status] as? Int,
      SCFrameStatus(rawValue: status) == .complete,
      let pixels = CMSampleBufferGetImageBuffer(buffer)
    else { return }
    var texture: CVMetalTexture?
    CVMetalTextureCacheCreateTextureFromImage(
      nil, textures, pixels, nil, .bgra8Unorm,
      CVPixelBufferGetWidth(pixels), CVPixelBufferGetHeight(pixels), 0, &texture)
    lock.lock()
    latest = texture
    let waiting = firstFrame
    firstFrame = nil
    lock.unlock()
    waiting?.resume()
  }

  @objc private func paint() {
    guard let cycle else { return }
    lock.lock()
    let picture = latest
    lock.unlock()
    guard let picture, let texture = CVMetalTextureGetTexture(picture),
      let drawable = layer.nextDrawable()
    else { return }

    // The picture only changes when the tube starts a new frame.
    let frame = ((ProcessInfo.processInfo.systemUptime - closed) * refreshHz).rounded(.down)
    let seconds = frame / refreshHz
    let size = layer.drawableSize
    var field = Field(
      size: SIMD2(Float(size.width), Float(size.height)),
      current: Float(cycle.amplitude(seconds)),
      angle: Float((2 * .pi * cycle.hz * seconds + cycle.phase).truncatingRemainder(dividingBy: 2 * .pi)),
      // How far the mains moves on while the tube paints one frame.
      perFrame: Float(2 * .pi * cycle.hz / refreshHz),
      reach: reach * Float(hypot(size.width, size.height)),
      middle: middle, spiral: spiral, stripes: stripes, dim: dim, uniform: uniform)

    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = drawable.texture
    pass.colorAttachments[0].loadAction = .dontCare
    pass.colorAttachments[0].storeAction = .store
    let commands = queue.makeCommandBuffer()!
    let encoder = commands.makeRenderCommandEncoder(descriptor: pass)!
    encoder.setRenderPipelineState(pipeline)
    encoder.setFragmentTexture(texture, index: 0)
    encoder.setFragmentBytes(&field, length: MemoryLayout<Field>.stride, index: 0)
    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    encoder.endEncoding()
    // Keep the captured surface alive until the GPU has read it.
    commands.addCompletedHandler { _ in _ = picture }
    commands.present(drawable)
    commands.commit()
  }
}
