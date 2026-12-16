// SPDX-License-Identifier: BSD-2-Clause-Patent
// Run with DRIVER MODE [NEW_OUTPUT_FILE]. With an output file, render one
// seeded pass for a byte comparison. Otherwise time 242 repeat submissions.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <IOSurface/IOSurface.h>
#import <IOKit/IOKitLib.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <time.h>
static uint64_t now_ns(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW); }

@interface NSObject (NativePort)
- (instancetype)initWithAcceleratorPort:(io_service_t)port;
@end
int main(int argc, char **argv) { @autoreleasepool {
    if (argc != 3 && argc != 4) return 64;
    const BOOL verify = argc == 4;
    const char *mode = argv[2];
    const BOOL blend = strcmp(mode, "opaque") != 0;
    const BOOL half = !strcmp(mode, "half");
    const BOOL tiny = !strcmp(mode, "tiny");
    const BOOL local = !strcmp(mode, "local");
    const BOOL noFetch = !strcmp(mode, "no-fetch");
    const BOOL frequent = !strcmp(mode, "fetch-16");
    const BOOL dense = !strcmp(mode, "fetch-240");
    const BOOL varying = !strcmp(mode, "gradient");
    if (!half && !tiny && !local && !noFetch && !frequent && !dense && !varying && blend && strcmp(mode, "mixed")) return 64;
    void *handle = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!handle) { fprintf(stderr, "load: %s\n",dlerror()); return 1; }
    Class klass = NSClassFromString(@"NativeAdrenoMetalDevice");
    Dl_info image = {};
    if (!klass || !dladdr((__bridge const void *)klass, &image)) return 2;
    if (strcmp(image.dli_fname, argv[1])) return 5;
    printf("Driver %s\n", image.dli_fname);
    io_service_t accelerator = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AGXAccelerator"));
    if (!accelerator) return 3;
    id<MTLDevice> dev = [[klass alloc] initWithAcceleratorPort:accelerator];
    IOObjectRelease(accelerator);
    if (!dev) return 4;
    printf("Device %s\n",dev.name.UTF8String);
    NSError *err = nil;
    NSString *source = @"#include <metal_stdlib>\nusing namespace metal;\n"
        "vertex float4 vs(uint v [[vertex_id]]) {"
        " return float4(v==1?3.0:-1.0, v==2?3.0:-1.0, 0, 1); }"
        "fragment half4 red() { return half4(1,0,0,0.5); }"
        "fragment half4 swaprb(half4 c [[color(0)]]) { return c.bgra; }";
    if (varying) {
        source = [source stringByReplacingOccurrencesOfString:@"half4 red() { return half4(1,0,0,0.5); }"
            withString:@"half4 red(float4 p [[position]]) { return half4(fract(p.x/317.0),fract(p.y/139.0),0.25,0.5); }"];
    }
    id<MTLLibrary> lib = [dev newLibraryWithSource:source options:nil error:&err];
    if (!lib) { NSLog(@"library %@",err); return 6; }
    id<MTLRenderPipelineState> pipes[2];
    for (int i=0; i<2; ++i) {
        MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new];
        pd.vertexFunction = [lib newFunctionWithName:@"vs"];
        pd.fragmentFunction = [lib newFunctionWithName:i ? @"swaprb" : @"red"];
        pd.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
        if (!i && blend) {
            pd.colorAttachments[0].blendingEnabled = YES;
            pd.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
            pd.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
        }
        pipes[i] = [dev newRenderPipelineStateWithDescriptor:pd error:&err];
        if (!pipes[i]) { NSLog(@"pipeline %@",err); return 7; }
    }
    const NSUInteger w=3200, h=2000;
    IOSurfaceRef surf = IOSurfaceCreate((__bridge CFDictionaryRef)@{
        (__bridge NSString *)kIOSurfaceWidth:@(w), (__bridge NSString *)kIOSurfaceHeight:@(h),
        (__bridge NSString *)kIOSurfaceBytesPerElement:@4, (__bridge NSString *)kIOSurfaceBytesPerRow:@(4*w),
        (__bridge NSString *)kIOSurfaceAllocSize:@(4*w*h), (__bridge NSString *)kIOSurfacePixelFormat:@(0x42475241)
    });
    if (!surf) return 8;
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                               width:w height:h mipmapped:NO];
    td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    id<MTLTexture> tex = [dev newTextureWithDescriptor:td iosurface:surf plane:0];
    id<MTLCommandQueue> q = [dev newCommandQueue];
    if (!tex || !q) return 9;
    MTLTextureDescriptor *small = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:64 height:64 mipmapped:NO];
    small.usage = MTLTextureUsageRenderTarget;
    id<MTLTexture> aux = [dev newTextureWithDescriptor:small];
    if (!aux) return 17;
    if (IOSurfaceLock(surf, 0, NULL)) return 20;
    uint32_t *seed = IOSurfaceGetBaseAddress(surf);
    for (NSUInteger i=0; i<w*h; ++i)
        seed[i] = verify ? (0xff000000u | ((i*2654435761u) & 0xffffffu)) : 0u;
    if (IOSurfaceUnlock(surf, 0, NULL)) return 21;
    for (int trial=0; trial<(verify ? 1 : 242); ++trial) { @autoreleasepool {
        uint64_t t0 = now_ns();
        id<MTLCommandBuffer> cb = [q commandBuffer];
        MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
        rp.colorAttachments[0].texture = aux;
        rp.colorAttachments[0].loadAction = MTLLoadActionClear;
        rp.colorAttachments[0].storeAction = MTLStoreActionStore;
        id<MTLRenderCommandEncoder> pre = [cb renderCommandEncoderWithDescriptor:rp];
        if (!pre) return 18;
        [pre setRenderPipelineState:pipes[0]];
        [pre drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [pre endEncoding];
        rp.colorAttachments[0].texture = tex;
        rp.colorAttachments[0].loadAction = MTLLoadActionLoad;
        rp.colorAttachments[0].storeAction = MTLStoreActionStore;
        id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rp];
        if (!enc) return 12;
        // Keep the draw count and the common pass fixed across all comparisons.
        for (int j=0; j<480; ++j) {
            int fetch = dense ? (j%2) : frequent ? (j%30==15) : (!noFetch && (j==160 || j==320));
            if (varying && (j == 479 || j == 239)) fetch = 1;
            [enc setRenderPipelineState:pipes[fetch]];
            NSUInteger x = local ? 0 : (j*47)%2700, y = local ? 0 : (j*23)%1700;
            if (varying && j == 479) { x = w - 500; y = h - 300; }
            [enc setScissorRect:(MTLScissorRect){x,y,tiny ? 32u : (half ? 250u : 500u),tiny ? 32u : 300u}];
            [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        }
        [enc endEncoding];
        uint64_t t1 = now_ns();
        [cb commit];
        uint64_t t2 = now_ns();
        [cb waitUntilCompleted];
        uint64_t t3 = now_ns();
        printf("frame %d %llu %llu %llu %llu\n",trial,t1-t0,t2-t1,t3-t2,t3-t0);
        if (cb.status != MTLCommandBufferStatusCompleted) { NSLog(@"command %@",cb.error); return 13; }
    }}
    if (IOSurfaceLock(surf, kIOSurfaceLockReadOnly, NULL)) return 22;
    uint32_t *pixels = IOSurfaceGetBaseAddress(surf);
    unsigned touched = 0;
    uint64_t digest = 14695981039346656037ULL;
    for (NSUInteger k=0; k<w*h; ++k) {
        uint32_t original = verify ? (0xff000000u | ((k*2654435761u) & 0xffffffu)) : 0u;
        touched += pixels[k] != original;
        digest = (digest ^ pixels[k]) * 1099511628211ULL;
    }
    printf("result mode=%s changed=%u digest=%016llx\n",mode,touched,digest);
    if (verify) {
        FILE *file = fopen(argv[3], "wbx");
        if (!file) return 25;
        size_t written = fwrite(pixels, sizeof(*pixels), w*h, file);
        if (fclose(file) || written != w*h) return 26;
    }
    if (IOSurfaceUnlock(surf, kIOSurfaceLockReadOnly, NULL)) return 23;
    if (!touched || touched==w*h) return 24;
    CFRelease(surf);
    return 0;
}}
