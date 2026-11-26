#import "DFRMirror.h"
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#include <assert.h>

@class DFRCaptureFrame;

@interface DFRFrameDecoder : NSObject
- (DFRCaptureFrame *)read:(NSURL *)url options:(NSUInteger)options;
@end

@interface DFRMirrorView (CaptureTesting)
- (void)presentCapture:(DFRCaptureFrame *)frame;
@end

@interface DFRWideCastFrame (TouchTesting)
- (BOOL)sourceRowAtPanelPoint:(CGPoint)point rect:(CGRect *)rect span:(CompactStripSpan *)span;
@end

static NSURL *makeFixture(NSURL *directory, NSUInteger keys, NSUInteger gap) {
    const size_t width = 1080, height = 60;
    CGColorSpaceRef color = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef bitmap = CGBitmapContextCreate(NULL, width, height, 8, width * 4, color,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(color);
    assert(bitmap);
    CGContextSetRGBFillColor(bitmap, 0, 0, 0, 1);
    CGContextFillRect(bitmap, CGRectMake(0, 0, width, height));
    for (NSUInteger key = 0; key < keys; ++key) {
        CGFloat x = 20 + (100 + gap) * key;
        CGContextSetRGBFillColor(bitmap, 0.267, 0.267, 0.267, 1);
        CGContextFillRect(bitmap, CGRectMake(x, 0, 100, height));
        if (!gap && key + 1 < keys) {
            // A thin dark divider is how the native Control Strip joins two keys.
            CGContextSetRGBFillColor(bitmap, 0.15, 0.15, 0.15, 1);
            CGContextFillRect(bitmap, CGRectMake(x + 99, 0, 1, height));
        }
        CGContextSetRGBFillColor(bitmap, 1, 1, 1, 1);
        CGContextFillRect(bitmap, CGRectMake(x + 40, 22, 20, 16));
    }

    NSURL *path = [directory URLByAppendingPathComponent:[NSString stringWithFormat:@"%lu-%lu.png", (unsigned long)keys, (unsigned long)gap]];
    CGImageDestinationRef destination = CGImageDestinationCreateWithURL((__bridge CFURLRef)path, CFSTR("public.png"), 1, NULL);
    CGImageRef image = CGBitmapContextCreateImage(bitmap);
    assert(destination && image);
    CGImageDestinationAddImage(destination, image, NULL);
    assert(CGImageDestinationFinalize(destination));
    CGImageRelease(image);
    CFRelease(destination);
    CGContextRelease(bitmap);
    return path;
}

int main(void) {
    @autoreleasepool {
        NSURL *directory = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
        assert([NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:NULL]);
        DFRFrameDecoder *decoder = [DFRFrameDecoder new];
        const NSUInteger matteAndArtwork = 3;
        NSURL *collapsedPath = makeFixture(directory, 2, 30);
        DFRCaptureFrame *collapsed = [decoder read:collapsedPath options:matteAndArtwork];
        DFRCaptureFrame *expanded = [decoder read:makeFixture(directory, 4, 30) options:matteAndArtwork];
        DFRCaptureFrame *blank = [decoder read:makeFixture(directory, 0, 30) options:matteAndArtwork];
        assert(collapsed && expanded && blank);

        const NSSize size = {95, 400};
        DFRMirrorView *view = [[DFRMirrorView alloc] initWithFrame:(NSRect){CGPointZero, size}];
        view.presentation = DFRMirrorPresentationVertical;
        view.removesBlackBackground = YES;
        view.verticalStyle = (DFRVerticalStyle){
            .referenceWidth = 90, .contentWidth = 90, .buttonScale = 1,
            .buttonPlateScale = 1, .buttonPlateWidthLimit = 90, .stylesButtonPlates = true,
        };
        [view setValue:[^(NSString *message, BOOL hasFrame) {
            assert(message.length && hasFrame);
        } copy] forKey:@"update"];
        __block NSUInteger commits = 0;
        view.compactLayoutChanged = ^{ ++commits; };
        [view presentCapture:collapsed];
        NSArray<CALayer *> *tiles = [view valueForKey:@"desktopTiles"];
        id collapsedArtwork = tiles[0].contents;
        NSUInteger collapsedRevision = view.buttonPlateRevision;
        assert(commits == 1 && collapsedArtwork && view.hasButtonPlates);
        assert([view buttonPlateRectsForSize:size].count == 2);

        [view presentCapture:expanded];
        [view presentCapture:blank];
        [view presentCapture:expanded];
        assert(commits == 1 && view.buttonPlateRevision == collapsedRevision);
        assert(tiles[0].contents == collapsedArtwork && [view buttonPlateRectsForSize:size].count == 2);

        [view presentCapture:expanded];
        assert(commits == 1 && tiles[0].contents == collapsedArtwork);

        [view setValue:@YES forKey:@"touchDown"];
        [NSThread sleepForTimeInterval:0.065];
        [view presentCapture:expanded];
        assert(tiles[0].contents == collapsedArtwork);
        [view setValue:@NO forKey:@"touchDown"];
        [view presentCapture:expanded];
        assert(commits == 2 && view.buttonPlateRevision > collapsedRevision);
        assert(tiles[0].contents != collapsedArtwork && [view buttonPlateRectsForSize:size].count == 4);

        // A captured frame may pick up the glass texture after a layout switch.
        id plain = [decoder read:collapsedPath options:0];
        id prepared = [decoder read:collapsedPath options:matteAndArtwork];
        assert(plain != prepared && [plain valueForKey:@"image"] == [prepared valueForKey:@"image"]);
        assert([decoder read:collapsedPath options:matteAndArtwork] == prepared);
        // The same capture can supply a transparent flat plate layer while
        // the horizontal, split Dock and Passport hit mapping stays in place.
        view.usesGlassButtonPlates = YES;
        view.presentation = DFRMirrorPresentationHorizontal;
        DFRCaptureFrame *flat = [decoder read:makeFixture(directory, 4, 30) options:7];
        [view presentCapture:flat];
        assert(view.hasButtonPlates && [view buttonPlateRectsForSize:size].count == 4);
        assert(tiles[0].contents == [(id)flat valueForKey:@"flatButtonArtwork"]);

        DFRMirrorView *right = [[DFRMirrorView alloc] initWithFrame:view.frame];
        right.presentation = DFRMirrorPresentationDock;
        right.usesGlassButtonPlates = YES;
        view.presentation = DFRMirrorPresentationDock;
        [view setDockOverlays:@[right]];
        view.dockSourceRange = NSMakeRange(0, 280);
        right.dockSourceRange = NSMakeRange(280, 800);
        assert([view buttonPlateRectsForSize:size].count == 2);
        assert([right buttonPlateRectsForSize:size].count == 2);

        [view setDockOverlays:@[]];
        view.frame = NSMakeRect(0, 0, TOUCHBAR_CAST_COLOR_WIDTH, TOUCHBAR_CAST_COLOR_HEIGHT);
        view.presentation = DFRMirrorPresentationPassport;
        [view presentCapture:flat];
        assert([view buttonPlateRectsForSize:size].count >= 4);
        NSArray<CALayer *> *rows = [view valueForKey:@"rowLayers"];
        assert(rows[0].contents == [(id)flat valueForKey:@"flatButtonArtwork"]);
        view.usesGlassButtonPlates = NO;
        assert([view buttonPlateRectsForSize:size].count == 0);
        assert(rows[0].contents != [(id)flat valueForKey:@"flatButtonArtwork"]);

        NSData *rgb565 = nil;
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:1];
        while (!(rgb565 = [view passportColorCastFrame]) && deadline.timeIntervalSinceNow > 0)
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
        assert(rgb565.length == TOUCHBAR_CAST_COLOR_FRAME_BYTES);
        const uint8_t *pixels = rgb565.bytes;
        CGFloat priorBottom = 0;
        NSUInteger visibleRows = 0;
        for (CALayer *row in rows) {
            if (row.hidden) continue;
            assert(fabs(NSMinX(row.frame) - 6) < 1e-6);
            assert(fabs(NSHeight(row.frame) - NSHeight(rows[0].frame)) < 1e-6);
            if (visibleRows) assert(fabs(priorBottom - NSMaxY(row.frame) - 6) < 1e-6);
            priorBottom = NSMinY(row.frame);
            size_t y = TOUCHBAR_CAST_COLOR_HEIGHT - 1 - (size_t)NSMidY(row.frame);
            size_t offset = y * TOUCHBAR_CAST_COLOR_STRIDE + 6 * 2;
            assert(pixels[offset - 2] == 0 && pixels[offset - 1] == 0);
            assert(pixels[offset] != 0 || pixels[offset + 1] != 0);
            ++visibleRows;
        }
        assert(visibleRows > 1 && visibleRows < PassportRowCount);

        NSData *wide = nil;
        deadline = [NSDate dateWithTimeIntervalSinceNow:1];
        while (!(wide = [view passportWideCastFrame]) && deadline.timeIntervalSinceNow > 0)
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
        assert(wide.length == TOUCHBAR_CAST_WIDE_FRAME_BYTES);
        const uint8_t *widePixels = wide.bytes;
        NSUInteger lit = 0;
        for (int y = 0; y < TOUCHBAR_CAST_WIDE_HEIGHT; ++y) {
            NSUInteger offset = y * TOUCHBAR_CAST_WIDE_STRIDE;
            for (int x = 0; x < TOUCHBAR_CAST_WIDE_WIDTH; ++x) {
                const BOOL litPixel = widePixels[offset + x*2] || widePixels[offset + x*2 + 1];
                if (x < 4 || x >= TOUCHBAR_CAST_WIDE_WIDTH - 4 || y < 4 || y >= TOUCHBAR_CAST_WIDE_HEIGHT - 4)
                    assert(!litPixel);
                if (litPixel) ++lit;
            }
        }
        assert(lit > 1000);

        DFRWideCastFrame *snapshot = [view passportWideCastSnapshot];
        assert([snapshot.pixels isEqualToData:wide]);
        CGRect rect;
        CompactStripSpan span;
        assert(![snapshot sourceRowAtPanelPoint:CGPointMake(2, 86) rect:&rect span:&span]);
        assert(![snapshot sourceRowAtPanelPoint:CGPointMake(40, 170) rect:&rect span:&span]);
        BOOL mapped = NO;
        for (int y = 5; y < TOUCHBAR_CAST_WIDE_HEIGHT - 5 && !mapped; ++y) {
            for (int x = 5; x < TOUCHBAR_CAST_WIDE_WIDTH - 5; ++x) {
                const size_t i = 2 * (y * TOUCHBAR_CAST_WIDE_WIDTH + x);
                if (!widePixels[i] && !widePixels[i + 1]) continue;
                const CGPoint point = CGPointMake(x + 0.5, TOUCHBAR_CAST_WIDE_HEIGHT - y - 0.5);
                assert([snapshot sourceRowAtPanelPoint:point rect:&rect span:&span]);
                assert(CGRectContainsPoint(rect, point) && span.end > span.start && span.end <= 1080);
                mapped = YES;
                break;
            }
        }
        assert(mapped);

        const NSSize horizontalSize = {400, 60};
        DFRMirrorView *joined = [[DFRMirrorView alloc] initWithFrame:(NSRect){NSZeroPoint, horizontalSize}];
        joined.usesGlassButtonPlates = YES;
        [joined setValue:[^(NSString *message, BOOL hasFrame) {
            assert(message.length && hasFrame);
        } copy] forKey:@"update"];
        DFRCaptureFrame *joinedCapture = [decoder read:makeFixture(directory, 2, 0) options:7];
        [joined presentCapture:joinedCapture];
        NSArray<NSValue *> *joinedPlates = [joined buttonPlateRectsForSize:horizontalSize];
        assert(joinedPlates.count == 2);
        assert(fabs(NSMinX(joinedPlates[1].rectValue) - NSMaxX(joinedPlates[0].rectValue) - 3) < 1e-6);
        assert(joined.compactPixelWidth >= 200);

        joined.presentation = DFRMirrorPresentationDock;
        joined.scrollsWideDockContent = YES;
        joinedPlates = [joined buttonPlateRectsForSize:horizontalSize];
        assert(joinedPlates.count == 2);
        assert(fabs(NSMinX(joinedPlates[1].rectValue) - NSMaxX(joinedPlates[0].rectValue) - 3) < 1e-6);

        joined.dockButtonSpacing = 7;
        for (NSUInteger i = 0; i < 2; ++i) {
            [joined setValue:@0 forKey:@"nextCompactCheck"];
            [joined presentCapture:joinedCapture];
        }
        joinedPlates = [joined buttonPlateRectsForSize:horizontalSize];
        assert(joinedPlates.count == 2);
        assert(fabs(NSMinX(joinedPlates[1].rectValue) - NSMaxX(joinedPlates[0].rectValue) - 7) < 1e-6);

        assert([NSFileManager.defaultManager removeItemAtURL:directory error:NULL]);
    }
    return 0;
}
