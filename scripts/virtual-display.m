// CI only: attaches a virtual 1920x1080 display for as long as this runs, to test multi-display setups.
// Uses a private CoreGraphics API, so it must never become part of the app.
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

@interface CGVirtualDisplayDescriptor : NSObject
@property(retain) dispatch_queue_t queue;
@property(retain) NSString *name;
@property unsigned int maxPixelsWide, maxPixelsHigh, productID, vendorID, serialNum;
@property CGSize sizeInMillimeters;
@end
@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned int)w height:(unsigned int)h refreshRate:(double)r;
@end
@interface CGVirtualDisplaySettings : NSObject
@property unsigned int hiDPI;
@property(retain) NSArray *modes;
@end
@interface CGVirtualDisplay : NSObject
@property(readonly) unsigned int displayID;
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)d;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)s;
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        CGVirtualDisplayDescriptor *d = [CGVirtualDisplayDescriptor new];
        d.queue = dispatch_get_main_queue();
        d.name = @"Test Display";
        d.maxPixelsWide = 1920;
        d.maxPixelsHigh = 1080;
        d.sizeInMillimeters = CGSizeMake(530, 300);
        d.vendorID = 0x4d55;
        d.productID = 1;
        d.serialNum = argc > 1 ? atoi(argv[1]) : 1; // a different number is a different display
        CGVirtualDisplay *display = [[CGVirtualDisplay alloc] initWithDescriptor:d];
        CGVirtualDisplaySettings *s = [CGVirtualDisplaySettings new];
        s.modes = @[ [[CGVirtualDisplayMode alloc] initWithWidth:1920 height:1080 refreshRate:60] ];
        BOOL ok = display && [display applySettings:s];
        printf("virtual display %u: %s\n", display.displayID, ok ? "attached" : "failed");
        fflush(stdout);
        if (!ok) return 1;
        CFRunLoopRun();
    }
    return 0;
}
