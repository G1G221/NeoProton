// ---------- NeoHUD inside the frame ----------
// NeoHUD.app renders its overlay picture into /tmp/neohud.bgra ("NHUD" header + premultiplied BGRA rows).
// Right before a drawable is handed back to the display, one small render pass draws that picture into it,
// so the HUD is part of the game's own frame and macOS can keep presenting Direct.
// Frame times measured here go to /tmp/neohud-game.txt for NeoHUD's FPS row and graph. NEO_HUD=0 turns it off.
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
typedef struct { char magic[4]; uint32_t w, h, corner, margin, stamp; } HudHeader;
static struct {
  int state;                       // 0 untried, 1 ready, -1 off
  id<MTLRenderPipelineState> pipe[2];   // [0] unorm target, [1] sRGB target
  id<MTLTexture> tex, texSrgb; uint32_t w, h, corner, margin; bool have;
  struct timespec mtime; double checked;
  id<MTLBuffer> rect; id<MTLResidencySet> res; id<MTL4ArgumentTable> table;
  id<MTL4CommandAllocator> alloc[3]; id<MTL4CommandBuffer> cb[3]; id<MTLSharedEvent> ev; uint64_t n;
  double last, winStart, secStart, winSum, secSum, secMax; int winN, secN; double hist[60][2]; int histN;
} H;
static double hudNow(void) { static mach_timebase_info_data_t tb; if (!tb.denom) mach_timebase_info(&tb); return (double)mach_absolute_time() * tb.numer / tb.denom / 1e9; }

static void hudCount(void) {
  double t = hudNow();
  if (H.last > 0) { double ft = (t - H.last) * 1000; H.winSum += ft; H.winN++; H.secSum += ft; H.secN++; if (ft > H.secMax) H.secMax = ft; }
  else H.winStart = H.secStart = t;
  H.last = t;
  if (t - H.secStart >= 1.0 && H.secN) {
    if (H.histN == 60) { memmove(H.hist, H.hist + 1, sizeof(H.hist[0]) * 59); H.histN = 59; }
    H.hist[H.histN][0] = H.secSum / H.secN; H.hist[H.histN][1] = H.secMax; H.histN++;
    H.secStart = t; H.secN = 0; H.secSum = 0; H.secMax = 0;
  }
  if (t - H.winStart >= 0.5 && H.winN) {
    FILE *f = fopen("/tmp/neohud-game.tmp", "w");
    if (f) {
      fprintf(f, "%ld %d %.1f %.2f\n", (long)time(NULL), getpid(), H.winN / (t - H.winStart), H.winSum / H.winN);
      for (int i = 0; i < H.histN; i++) fprintf(f, "%.2f,%.2f%s", H.hist[i][0], H.hist[i][1], i + 1 < H.histN ? ";" : "");
      fprintf(f, "\n"); fclose(f); rename("/tmp/neohud-game.tmp", "/tmp/neohud-game.txt");
    }
    H.winStart = t; H.winN = 0; H.winSum = 0;
  }
}

static bool hudSetup(id<MTLDevice> dev) {
  if (H.state) return H.state > 0;
  H.state = -1;
  const char *e = getenv("NEO_HUD"); if (e && e[0] == '0') return false;
  NSString *src = @"#include <metal_stdlib>\nusing namespace metal;\n"
    "struct V { float4 p [[position]]; float2 uv; };\n"
    "vertex V vs(uint i [[vertex_id]], constant float4 &r [[buffer(0)]]) { float2 c = float2(i & 1, i >> 1); V o; o.p = float4(mix(r.xy, r.zw, c), 0, 1); o.uv = c; return o; }\n"
    "fragment float4 fs(V v [[stage_in]], texture2d<float> t [[texture(0)]]) { constexpr sampler s(filter::nearest); return t.sample(s, v.uv); }\n";
  NSError *err = nil;
  id<MTLLibrary> lib = [dev newLibraryWithSource:src options:nil error:&err];
  if (!lib) { NSLog(@"NeoHUD: shader: %@", err); return false; }
  for (int k = 0; k < 2; k++) {
    MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
    d.vertexFunction = [[lib newFunctionWithName:@"vs"] autorelease]; d.fragmentFunction = [[lib newFunctionWithName:@"fs"] autorelease];
    MTLRenderPipelineColorAttachmentDescriptor *c = d.colorAttachments[0];
    c.pixelFormat = k ? MTLPixelFormatBGRA8Unorm_sRGB : MTLPixelFormatBGRA8Unorm; c.blendingEnabled = YES;
    c.sourceRGBBlendFactor = c.sourceAlphaBlendFactor = MTLBlendFactorOne;
    c.destinationRGBBlendFactor = c.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    H.pipe[k] = [dev newRenderPipelineStateWithDescriptor:d error:&err];
    [d release];
    if (!H.pipe[k]) { NSLog(@"NeoHUD: pipeline: %@", err); [lib release]; return false; }
  }
  [lib release];
  H.rect = [dev newBufferWithLength:256 options:MTLResourceStorageModeShared];
  MTLResidencySetDescriptor *rd = [[MTLResidencySetDescriptor alloc] init]; rd.initialCapacity = 8;
  H.res = [dev newResidencySetWithDescriptor:rd error:&err]; [rd release];
  MTL4ArgumentTableDescriptor *td = [[MTL4ArgumentTableDescriptor alloc] init]; td.maxBufferBindCount = 1; td.maxTextureBindCount = 1;
  H.table = [dev newArgumentTableWithDescriptor:td error:&err]; [td release];
  for (int i = 0; i < 3; i++) { H.alloc[i] = [dev newCommandAllocator]; H.cb[i] = [dev newCommandBuffer]; }
  H.ev = [dev newSharedEvent];
  if (!H.rect || !H.res || !H.table || !H.cb[2] || !H.ev) return false;
  [H.res addAllocation:H.rect]; [H.res commit];
  H.state = 1;
  return true;
}

static void hudPicture(id<MTLDevice> dev) {
  double t = hudNow();
  if (t - H.checked < 0.25) return;
  H.checked = t;
  struct stat st;
  if (stat("/tmp/neohud.bgra", &st) != 0 || time(NULL) - st.st_mtime > 3) { H.have = false; return; }
  if (H.have && st.st_mtimespec.tv_sec == H.mtime.tv_sec && st.st_mtimespec.tv_nsec == H.mtime.tv_nsec) return;
  int fd = open("/tmp/neohud.bgra", O_RDONLY); if (fd < 0) { H.have = false; return; }
  HudHeader h;
  if (read(fd, &h, sizeof h) != sizeof h || memcmp(h.magic, "NHUD", 4) || !h.w || !h.h || h.w > 2048 || h.h > 2048) { close(fd); H.have = false; return; }
  size_t n = (size_t)h.w * h.h * 4; void *px = malloc(n);
  bool ok = px && read(fd, px, n) == (ssize_t)n; close(fd);
  if (ok) {
    if (!H.tex || H.w != h.w || H.h != h.h) {
      // the GPU may still read the old texture from a frame in flight: wait for those first
      if (H.n) [H.ev waitUntilSignaledValue:H.n timeoutMS:200];
      if (H.tex) { [H.res removeAllocation:H.tex]; [H.tex release]; [H.texSrgb release]; }
      MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:h.w height:h.h mipmapped:NO];
      d.usage = MTLTextureUsageShaderRead | MTLTextureUsagePixelFormatView; d.storageMode = MTLStorageModeShared;
      H.tex = [dev newTextureWithDescriptor:d]; H.texSrgb = [H.tex newTextureViewWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB];
      [H.res addAllocation:H.tex]; [H.res commit]; H.w = h.w; H.h = h.h;
    }
    [H.tex replaceRegion:MTLRegionMake2D(0, 0, h.w, h.h) mipmapLevel:0 withBytes:px bytesPerRow:h.w * 4];
    H.corner = h.corner; H.margin = h.margin; H.mtime = st.st_mtimespec; H.have = true;
  }
  free(px);
}

// Called between waitForDrawable and signalDrawable, after the game's command buffers were committed.
static void hudDraw(M4Queue *q, id<CAMetalDrawable> d) {
  if (H.state < 0) return;
  hudCount();
  id<MTLTexture> target = d.texture;
  if (!target || !hudSetup(q->device)) return;
  hudPicture(q->device);
  if (!H.have) return;
  MTLPixelFormat fmt = target.pixelFormat;
  int k = (fmt == MTLPixelFormatBGRA8Unorm_sRGB) ? 1 : (fmt == MTLPixelFormatBGRA8Unorm) ? 0 : -1;
  if (k < 0) return;
  static bool added;
  if (!added) { [q->queue addResidencySet:H.res]; added = true; }
  unsigned i = H.n % 3;
  if (H.n >= 3) [H.ev waitUntilSignaledValue:H.n - 2 timeoutMS:100];   // allocator i was last used by frame n-3
  [H.alloc[i] reset];
  float W = target.width, Hh = target.height, m = H.margin;
  float x = (H.corner & 1) ? W - m - H.w : m, y = (H.corner & 2) ? Hh - m - H.h : m;   // 0 TL, 1 TR, 2 BL, 3 BR
  float *r = (float *)H.rect.contents + (i * 4);
  r[0] = x / W * 2 - 1; r[1] = 1 - y / Hh * 2; r[2] = (x + H.w) / W * 2 - 1; r[3] = 1 - (y + H.h) / Hh * 2;
  id<MTL4CommandBuffer> cb = H.cb[i];
  [cb beginCommandBufferWithAllocator:H.alloc[i]];
  MTL4RenderPassDescriptor *rp = [[MTL4RenderPassDescriptor alloc] init];
  rp.colorAttachments[0].texture = target; rp.colorAttachments[0].loadAction = MTLLoadActionLoad; rp.colorAttachments[0].storeAction = MTLStoreActionStore;
  id<MTL4RenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:rp];
  [rp release];
  if (e) {
    // earlier command buffers on this queue (the game's frame) must finish writing the drawable first
    [e barrierAfterQueueStages:MTLStageVertex | MTLStageFragment | MTLStageDispatch | MTLStageBlit
                  beforeStages:MTLStageFragment visibilityOptions:MTL4VisibilityOptionDevice];
    [e setRenderPipelineState:H.pipe[k]];
    [H.table setAddress:H.rect.gpuAddress + i * 16 atIndex:0];
    [H.table setTexture:(k ? H.texSrgb : H.tex).gpuResourceID atIndex:0];
    [e setArgumentTable:H.table atStages:MTLRenderStageVertex | MTLRenderStageFragment];
    [e drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
    [e endEncoding];
  }
  [cb endCommandBuffer];
  [q->queue commit:&cb count:1];
  [q->queue signalEvent:H.ev value:++H.n];
}
