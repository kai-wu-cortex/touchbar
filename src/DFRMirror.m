#import "DFRMirror.h"
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <libkern/OSByteOrder.h>

typedef int (*DFRStatusGetter)(void);
typedef void (*DFRStatusSetter)(int);
typedef CGSize (*DFRScreenSizeGetter)(void);
typedef void (*DFRMouseEventPoster)(NSEventType, CGPoint);

enum { CaptureSlots = 3, PassportSideMargin = 6, PassportVerticalMargin = 10, PassportRowGap = 6,
       WideSideMargin = 4, WideVerticalMargin = 4, WideRowGap = 4, WideRowHeight = 82 };

typedef NS_OPTIONS(NSUInteger, DFRFrameOptions) {
    DFRFrameMatte = 1 << 0,
    DFRFrameButtonArtwork = 1 << 1,
    DFRFrameFlatButtonArtwork = 1 << 2,
};

static dispatch_queue_t captureWorkQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("local.phosphor.TouchBarCapture",
            dispatch_queue_attr_make_with_autorelease_frequency(
                dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0),
                DISPATCH_AUTORELEASE_FREQUENCY_WORK_ITEM));
    });
    return queue;
}

// Clear only near-black pixels connected to the outer edge. Dark detail
// enclosed by a button remains visible, as do colored icons and labels.
static void visitBackdrop(uint32_t index, uint8_t *pixels, uint32_t *queue, size_t *tail) {
    uint8_t *pixel = pixels + (size_t)index * 4;
    if (!pixel[3] || MAX(MAX(pixel[0], pixel[1]), pixel[2]) > 14) return;
    memset(pixel, 0, 4);
    queue[(*tail)++] = index;
}

static CGImageRef copyWithoutBackdrop(CGImageRef frame, NSMutableData *scratch) {
    const size_t width = CGImageGetWidth(frame), height = CGImageGetHeight(frame);
    if (!width || !height || width > UINT32_MAX / height) return NULL;
    const size_t count = width * height;
    scratch.length = count * sizeof(uint32_t);
    uint32_t *queue = scratch.mutableBytes;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, width * 4, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!context) return NULL;
    CGContextDrawImage(context, CGRectMake(0, 0, width, height), frame);

    uint8_t *pixels = CGBitmapContextGetData(context);
    size_t tail = 0;
    for (size_t x = 0; x < width; ++x) {
        visitBackdrop((uint32_t)x, pixels, queue, &tail);
        visitBackdrop((uint32_t)(count - width + x), pixels, queue, &tail);
    }
    for (size_t y = 1; y + 1 < height; ++y) {
        visitBackdrop((uint32_t)(y * width), pixels, queue, &tail);
        visitBackdrop((uint32_t)((y + 1) * width - 1), pixels, queue, &tail);
    }
    for (size_t head = 0; head < tail; ++head) {
        const uint32_t index = queue[head];
        const size_t x = index % width;
        if (x) visitBackdrop(index - 1, pixels, queue, &tail);
        if (x + 1 < width) visitBackdrop(index + 1, pixels, queue, &tail);
        if (index >= width) visitBackdrop((uint32_t)(index - width), pixels, queue, &tail);
        if (index + width < count) visitBackdrop((uint32_t)(index + width), pixels, queue, &tail);
    }
    CGImageRef result = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    return result;
}

// A standalone label is baked onto black in the system image. Rebuild its
// grayscale coverage as white ink so the original glyphs stay legible over the desktop.
static CGImageRef copyWithReadableLabels(CGImageRef matte, const VerticalControls *controls) {
    if (!matte || !controls->bare_labels) return NULL;
    const size_t width = CGImageGetWidth(matte), height = CGImageGetHeight(matte), stride = width * 4;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef canvas = CGBitmapContextCreate(NULL, width, height, 8, stride, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!canvas) return NULL;
    CGContextDrawImage(canvas, CGRectMake(0, 0, width, height), matte);
    uint8_t *pixels = CGBitmapContextGetData(canvas);
    for (size_t i = 0; i < controls->strip.count; ++i) {
        if (!(controls->bare_labels & (UINT64_C(1) << i))) continue;
        const CompactStripSpan span = controls->strip.spans[i];
        unsigned peak = 0;
        for (size_t y = 0; y < height; ++y) {
            for (size_t x = span.start; x < span.end; ++x) {
                const uint8_t *sample = pixels + y * stride + x * 4;
                peak = MAX(peak, MAX(MAX(sample[0], sample[1]), sample[2]));
            }
        }
        if (!peak) continue;
        for (size_t y = 0; y < height; ++y) {
            for (size_t x = span.start; x < span.end; ++x) {
                uint8_t *pixel = pixels + y * stride + x * 4;
                unsigned level = MAX(MAX(pixel[0], pixel[1]), pixel[2]);
                memset(pixel, (int)((level * 255 + peak / 2) / peak), 4);
            }
        }
    }
    CGImageRef image = CGBitmapContextCreateImage(canvas);
    CGContextRelease(canvas);
    return image;
}

static CGImageRef copyButtonArtwork(CGImageRef image, const VerticalControls *controls, BOOL isolate) {
    if (!controls->button_plates) return NULL;
    const size_t width = CGImageGetWidth(image), height = CGImageGetHeight(image), stride = width * 4;
    CGColorSpaceRef color = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef canvas = CGBitmapContextCreate(NULL, width, height, 8, stride, color,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(color);
    if (!canvas) return NULL;
    CGContextDrawImage(canvas, CGRectMake(0, 0, width, height), image);
    compact_strip_extract_button_artwork(controls, CGBitmapContextGetData(canvas), width, height, stride, isolate);
    CGImageRef artwork = CGBitmapContextCreateImage(canvas);
    CGContextRelease(canvas);
    return artwork;
}

static CompactStrip measureStrip(CGImageRef image, CompactStrip *groups, CompactStripCuts *cuts,
                                 VerticalControls *verticalControls, PassportRows *passportRows, PassportRows *wideRows) {
    size_t width = CGImageGetWidth(image), height = CGImageGetHeight(image);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef canvas = CGBitmapContextCreate(NULL, width, height, 8, width * 4, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!canvas) return (CompactStrip){0};
    CGContextDrawImage(canvas, CGRectMake(0, 0, width, height), image);
    const uint8_t *pixels = CGBitmapContextGetData(canvas);
    CompactStrip strip = compact_strip_find(pixels, width, height, width * 4);
    *groups = compact_strip_groups(pixels, width, height, width * 4);
    *cuts = compact_strip_button_cuts(pixels, width, height, width * 4, groups);
    CompactStripCuts candidates = compact_strip_candidate_cuts(pixels, width, height, width * 4, groups, cuts);
    CompactStrip buttons = compact_strip_refine(&strip, cuts);
    buttons = compact_strip_refine(&buttons, &candidates);
    *verticalControls = compact_strip_vertical_controls(&buttons, pixels, width, height, width * 4);
    CompactStrip passportButtons = compact_strip_trim_vertical_buttons(&buttons, pixels, width, height, width * 4);
    *passportRows = compact_strip_passport_rows(&passportButtons, height,
        TOUCHBAR_CAST_COLOR_WIDTH - 2 * PassportSideMargin, TOUCHBAR_CAST_COLOR_HEIGHT - 2 * PassportVerticalMargin,
        PassportRowGap);
    *wideRows = compact_strip_passport_rows(&passportButtons, height,
        TOUCHBAR_CAST_WIDE_WIDTH - 2 * WideSideMargin,
        TOUCHBAR_CAST_WIDE_HEIGHT - 2 * WideVerticalMargin, WideRowGap);
    CGContextRelease(canvas);
    return strip;
}

static BOOL sameStrip(const CompactStrip *a, const CompactStrip *b) {
    return a->count == b->count && memcmp(a->spans, b->spans, a->count * sizeof a->spans[0]) == 0;
}

static BOOL sameCuts(const CompactStripCuts *a, const CompactStripCuts *b) {
    return a->count == b->count && memcmp(a->positions, b->positions, a->count * sizeof a->positions[0]) == 0;
}

static BOOL sameVerticalControls(const VerticalControls *a, const VerticalControls *b) {
    return a->wide_labels == b->wide_labels && a->bare_labels == b->bare_labels &&
           a->button_plates == b->button_plates &&
           a->native_scroll.start == b->native_scroll.start && a->native_scroll.end == b->native_scroll.end &&
           sameStrip(&a->strip, &b->strip);
}

static BOOL sameCapturePixels(NSData *first, NSData *second) {
    if ([first isEqualToData:second]) return YES;
    if (first.length != second.length || first.length < 54) return NO;
    const uint8_t *a = first.bytes, *b = second.bytes;
    // BMP scanline padding is unspecified. Compare only the BGR pixels in
    // each row so a steady frame can go idle even when those bytes change.
    if (a[0] != 'B' || a[1] != 'M' || memcmp(a, b, 54) != 0 ||
        OSReadLittleInt16(a, 28) != 24 || OSReadLittleInt32(a, 30) != 0) return NO;
    const uint32_t offset = OSReadLittleInt32(a, 10);
    const int32_t width = (int32_t)OSReadLittleInt32(a, 18);
    const int32_t signedHeight = (int32_t)OSReadLittleInt32(a, 22);
    if (width <= 0 || signedHeight == 0 || signedHeight < -128 || signedHeight > 128 ||
        offset < 54 || offset > first.length) return NO;
    const size_t height = (size_t)abs(signedHeight);
    const size_t pixelBytes = (size_t)width * 3;
    const size_t stride = (pixelBytes + 3) & ~(size_t)3;
    if (stride > (first.length - offset) / height) return NO;
    for (size_t row = 0; row < height; ++row) {
        const size_t start = offset + row * stride;
        if (memcmp(a + start, b + start, pixelBytes) != 0) return NO;
    }
    return YES;
}

@interface DFRCaptureFrame : NSObject {
@public
    NSData *bytes;
    id image;
    id matte;
    id verticalMatte;
    id verticalButtonArtwork;
    id flatButtonArtwork;
    DFRFrameOptions options;
    CompactStrip strip;
    CompactStrip groups;
    CompactStripCuts cuts;
    VerticalControls verticalControls;
    PassportRows rows;
    PassportRows wideRows;
}
@end

@implementation DFRCaptureFrame
@end

@interface DFRFrameDecoder : NSObject
- (DFRCaptureFrame *)read:(NSURL *)url options:(DFRFrameOptions)options;
@end

@implementation DFRFrameDecoder {
    DFRCaptureFrame *_previous;
    NSMutableData *_backdropScratch;
}

// The capture queue owns the decoder. Published frames are immutable.
- (DFRCaptureFrame *)read:(NSURL *)url options:(DFRFrameOptions)options {
    NSData *bytes = [NSData dataWithContentsOfURL:url];
    if (!bytes) return nil;
    BOOL same = _previous && sameCapturePixels(_previous->bytes, bytes);
    if (same && ((_previous->options & options) == options)) return _previous;
    if (same) options |= _previous->options;

    DFRCaptureFrame *decoded = [DFRCaptureFrame new];
    decoded->bytes = bytes;
    if (same) {
        decoded->image = _previous->image;
        decoded->strip = _previous->strip;
        decoded->groups = _previous->groups;
        decoded->cuts = _previous->cuts;
        decoded->verticalControls = _previous->verticalControls;
        decoded->rows = _previous->rows;
        decoded->wideRows = _previous->wideRows;
    } else {
        CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)bytes, NULL);
        if (!source) return nil;
        NSDictionary *imageOptions = @{(__bridge NSString *)kCGImageSourceShouldCacheImmediately: @YES};
        CGImageRef frame = CGImageSourceCreateImageAtIndex(source, 0, (__bridge CFDictionaryRef)imageOptions);
        CFRelease(source);
        if (!frame) return nil;
        if (CGImageGetHeight(frame) > 128 || CGImageGetWidth(frame) <= 10 * CGImageGetHeight(frame)) {
            CGImageRelease(frame);
            return nil;
        }
        decoded->image = (__bridge_transfer id)frame;
        decoded->strip = measureStrip(frame, &decoded->groups, &decoded->cuts,
                                      &decoded->verticalControls, &decoded->rows, &decoded->wideRows);
    }
    CGImageRef frame = (__bridge CGImageRef)decoded->image;
    decoded->options = options;

    if (same && (_previous->options & DFRFrameMatte)) {
        decoded->matte = _previous->matte;
        decoded->verticalMatte = _previous->verticalMatte;
    } else if (options & DFRFrameMatte) {
        if (!_backdropScratch) _backdropScratch = [NSMutableData data];
        decoded->matte = (__bridge_transfer id)copyWithoutBackdrop(frame, _backdropScratch);
        decoded->verticalMatte = (__bridge_transfer id)copyWithReadableLabels(
            (__bridge CGImageRef)decoded->matte, &decoded->verticalControls);
    } else {
        _backdropScratch = nil;
    }
    if (same && (_previous->options & DFRFrameButtonArtwork)) {
        decoded->verticalButtonArtwork = _previous->verticalButtonArtwork;
    } else if (options & DFRFrameButtonArtwork) {
        decoded->verticalButtonArtwork = (__bridge_transfer id)copyButtonArtwork(frame, &decoded->verticalControls, YES);
    }
    if (same && (_previous->options & DFRFrameFlatButtonArtwork)) {
        decoded->flatButtonArtwork = _previous->flatButtonArtwork;
    } else if (options & DFRFrameFlatButtonArtwork) {
        CGImageRef base = decoded->matte ? (__bridge CGImageRef)decoded->matte : frame;
        decoded->flatButtonArtwork = (__bridge_transfer id)copyButtonArtwork(base, &decoded->verticalControls, NO);
    }
    _previous = decoded;
    return decoded;
}
@end

static CGRect passportRowRect(const PassportRows *rows, NSUInteger row, size_t sourceHeight,
                              CGSize canvas, CGFloat sideMargin, CGFloat verticalMargin, CGFloat gap, CGFloat heightLimit) {
    if (row >= rows->count || !rows->scale_width || !sourceHeight) return CGRectZero;
    const CGFloat availableWidth = canvas.width - 2 * sideMargin;
    const CGFloat gaps = gap * (rows->count - 1);
    const CGFloat fit = MIN(availableWidth * sourceHeight / rows->scale_width,
        (canvas.height - 2 * verticalMargin - gaps) / rows->count);
    const CGFloat slotHeight = floor(heightLimit > 0 ? MIN(fit, heightLimit) : fit);
    const size_t sourceWidth = rows->spans[row].end - rows->spans[row].start;
    const CGFloat rowHeight = floor(MIN(slotHeight, availableWidth * sourceHeight / sourceWidth));
    const CGFloat measuredWidth = sourceWidth * rowHeight / sourceHeight;
    const CGFloat width = heightLimit > 0 ? floor(measuredWidth) : measuredWidth;
    const CGFloat bottom = floor((canvas.height - rows->count * slotHeight - gaps) / 2);
    const CGFloat y = bottom + (rows->count - 1 - row) * (slotHeight + gap) + floor((slotHeight - rowHeight) / 2);
    return CGRectMake(sideMargin, y, width, rowHeight);
}

@interface DFRWideCastFrame ()
- (instancetype)initWithPixels:(NSData *)pixels rows:(PassportRows)rows imageSize:(CGSize)imageSize;
- (BOOL)sourceRowAtPanelPoint:(CGPoint)point rect:(CGRect *)rect span:(CompactStripSpan *)span;
@property (nonatomic, readonly) CGSize imageSize;
@end

@implementation DFRWideCastFrame {
    PassportRows _rows;
}
- (instancetype)initWithPixels:(NSData *)pixels rows:(PassportRows)rows imageSize:(CGSize)imageSize {
    self = [super init];
    if (self) {
        _pixels = pixels;
        _rows = rows;
        _imageSize = imageSize;
    }
    return self;
}
- (BOOL)hasSameLayoutAsFrame:(DFRWideCastFrame *)frame {
    return CGSizeEqualToSize(_imageSize, frame->_imageSize) &&
        _rows.count == frame->_rows.count && _rows.scale_width == frame->_rows.scale_width &&
        memcmp(_rows.spans, frame->_rows.spans, _rows.count * sizeof _rows.spans[0]) == 0;
}
- (BOOL)sourceRowAtPanelPoint:(CGPoint)point rect:(CGRect *)rect span:(CompactStripSpan *)span {
    const CGSize size = CGSizeMake(TOUCHBAR_CAST_WIDE_WIDTH, TOUCHBAR_CAST_WIDE_HEIGHT);
    for (NSUInteger i = 0; i < _rows.count; ++i) {
        CGRect row = passportRowRect(&_rows, i, (size_t)_imageSize.height, size,
                                     WideSideMargin, WideVerticalMargin, WideRowGap, WideRowHeight);
        if (CGRectContainsPoint(row, point)) {
            *rect = row;
            *span = _rows.spans[i];
            return YES;
        }
    }
    return NO;
}
@end

static void drawPassportRows(CGContextRef canvas, CGImageRef image, const PassportRows *rows,
                             CGSize size, CGFloat sideMargin, CGFloat verticalMargin, CGFloat gap, CGFloat heightLimit) {
    const size_t sourceHeight = CGImageGetHeight(image);
    CGContextSetInterpolationQuality(canvas, kCGInterpolationMedium);
    for (NSUInteger row = 0; row < rows->count; ++row) {
        const CompactStripSpan span = rows->spans[row];
        CGImageRef slice = CGImageCreateWithImageInRect(image,
            CGRectMake(span.start, 0, span.end - span.start, sourceHeight));
        if (!slice) continue;
        const CGRect rect = passportRowRect(rows, row, sourceHeight, size, sideMargin, verticalMargin, gap, heightLimit);
        if (heightLimit > 0) {
            const BOOL oneToOne = rect.size.width == span.end - span.start && rect.size.height == sourceHeight;
            CGContextSetInterpolationQuality(canvas, oneToOne ? kCGInterpolationNone : kCGInterpolationHigh);
        }
        CGContextDrawImage(canvas, rect, slice);
        CGImageRelease(slice);
    }
}

static NSData *encodeMonochromePassportFrame(CGImageRef image, const PassportRows *rows) {
    const int width = TOUCHBAR_CAST_WIDTH, height = TOUCHBAR_CAST_HEIGHT;
    CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
    CGContextRef canvas = CGBitmapContextCreate(NULL, width, height, 8, width, gray, (CGBitmapInfo)kCGImageAlphaNone);
    CGColorSpaceRelease(gray);
    if (!canvas) return nil;
    CGContextSetGrayFillColor(canvas, 0, 1);
    CGContextFillRect(canvas, CGRectMake(0, 0, width, height));
    drawPassportRows(canvas, image, rows, CGSizeMake(width, height), 3, 3, 2, 0);

    NSMutableData *output = [NSMutableData dataWithLength:TOUCHBAR_CAST_FRAME_BYTES];
    uint8_t *packed = output.mutableBytes;
    const uint8_t *luma = CGBitmapContextGetData(canvas);
    // Keep labels bright while making the bar's darker controls visible as sparse dots.
    static const uint8_t bayer[4][4] = {{0,8,2,10}, {12,4,14,6}, {3,11,1,9}, {15,7,13,5}};
    for (int y = 0; y < height; ++y) {
        for (int x = 0; x < width; ++x) {
            const int i = y * width + x;
            if (luma[i] >= 48 + 9 * bayer[y % 4][x % 4]) packed[i / 8] |= 0x80 >> (i % 8);
        }
    }
    CGContextRelease(canvas);
    return output;
}

static NSData *encodeColorPassportFrame(CGImageRef image, const PassportRows *rows, BOOL wide) {
    const int width = wide ? TOUCHBAR_CAST_WIDE_WIDTH : TOUCHBAR_CAST_COLOR_WIDTH;
    const int height = wide ? TOUCHBAR_CAST_WIDE_HEIGHT : TOUCHBAR_CAST_COLOR_HEIGHT;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef canvas = CGBitmapContextCreate(NULL, width, height, 8, width * 4, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!canvas) return nil;
    CGContextSetRGBFillColor(canvas, 0, 0, 0, 1);
    CGContextFillRect(canvas, CGRectMake(0, 0, width, height));
    drawPassportRows(canvas, image, rows, CGSizeMake(width, height),
                     wide ? WideSideMargin : PassportSideMargin, wide ? WideVerticalMargin : PassportVerticalMargin,
                     wide ? WideRowGap : PassportRowGap, wide ? WideRowHeight : 0);

    NSMutableData *output = [NSMutableData dataWithLength:wide ? TOUCHBAR_CAST_WIDE_FRAME_BYTES : TOUCHBAR_CAST_COLOR_FRAME_BYTES];
    uint8_t *packed = output.mutableBytes;
    const uint8_t *rgba = CGBitmapContextGetData(canvas);
    for (int i = 0; i < width * height; ++i) {
        const uint8_t *pixel = rgba + 4 * i;
        const uint16_t rgb = ((pixel[0] & 0xf8) << 8) | ((pixel[1] & 0xfc) << 3) | (pixel[2] >> 3);
        packed[2 * i] = rgb >> 8;
        packed[2 * i + 1] = rgb;
    }
    CGContextRelease(canvas);
    return output;
}

typedef NS_ENUM(NSUInteger, PassportCastFormat) {
    PassportCastMonochrome,
    PassportCastColor,
    PassportCastWide,
    PassportCastFormatCount,
};

static dispatch_queue_t passportEncodingQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("local.phosphor.PassportEncoding",
            dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    });
    return queue;
}

@interface PassportFrameEncoder : NSObject
- (NSData *)encode:(CGImageRef)image format:(PassportCastFormat)format rows:(PassportRows)rows;
@end

@implementation PassportFrameEncoder

- (NSData *)encode:(CGImageRef)image format:(PassportCastFormat)format rows:(PassportRows)rows {
    return format == PassportCastMonochrome
        ? encodeMonochromePassportFrame(image, &rows)
        : encodeColorPassportFrame(image, &rows, format == PassportCastWide);
}
@end

@class DFRCaptureSession;
typedef void (^DFRCaptureDelivery)(DFRCaptureSession *, DFRCaptureFrame *, NSString *);

// The capture queue owns the process slots, decoder, cadence and pending frame.
// At most one delivery to AppKit can be outstanding.
@interface DFRCaptureSession : NSObject
- (instancetype)initWithDirectory:(NSURL *)directory delivery:(DFRCaptureDelivery)delivery;
- (void)startWithOptions:(DFRFrameOptions)options;
- (void)setFrameOptions:(DFRFrameOptions)options;
- (void)boost;
- (void)measureInteractionFrom:(NSTimeInterval)start;
- (void)stop;
- (void)stopAndWait;
@end

@implementation DFRCaptureSession {
    NSURL *_directory;
    NSURL *_files[CaptureSlots];
    NSTask *_tasks[CaptureSlots];
    NSTimeInterval _started[CaptureSlots];
    dispatch_source_t _clock;
    DFRFrameDecoder *_decoder;
    DFRCaptureDelivery _delivery;
    DFRCaptureFrame *_lastSample;
    DFRCaptureFrame *_pendingFrame;
    BOOL _deliveryPending;
    DFRFrameOptions _frameOptions;
    BOOL _usesPNG;
    BOOL _receivedFrame;
    NSUInteger _sequence;
    NSUInteger _newestSequence;
    NSUInteger _failures;
    NSUInteger _unreadableBMPs;
    NSTimeInterval _activeUntil;
    NSTimeInterval _nextLaunch;
    NSTimeInterval _retryAfter;
    NSTimeInterval _period;
    BOOL _logPerformance;
    BOOL _continuousProbe;
    NSUInteger _samples;
    NSUInteger _changes;
    NSUInteger _delivered;
    NSTimeInterval _performanceStart;
    NSTimeInterval _interactionStart;
    NSUInteger _interactionSamples;
    NSUInteger _interactionChanges;
    NSTimeInterval _interactionFirstChange;
}

- (instancetype)initWithDirectory:(NSURL *)directory delivery:(DFRCaptureDelivery)delivery {
    if ((self = [super init])) {
        _directory = directory;
        _delivery = [delivery copy];
        NSDictionary *environment = NSProcessInfo.processInfo.environment;
        _logPerformance = [environment[@"TOUCH_BAR_LAB_PERF_LOG"] isEqualToString:@"1"];
        _continuousProbe = _logPerformance && [environment[@"TOUCH_BAR_LAB_PERF_CONTINUOUS"] isEqualToString:@"1"];
        for (NSUInteger slot = 0; slot < CaptureSlots; ++slot) {
            _files[slot] = [directory URLByAppendingPathComponent:[NSString stringWithFormat:@"frame-%lu.capture", slot]];
        }
    }
    return self;
}

- (void)startWithOptions:(DFRFrameOptions)options {
    dispatch_async(captureWorkQueue(), ^{
        self->_frameOptions = options;
        self->_decoder = [DFRFrameDecoder new];
        self->_clock = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, captureWorkQueue());
        __weak typeof(self) weakSelf = self;
        dispatch_source_set_event_handler(self->_clock, ^{ [weakSelf requestFrame]; });
        self->_performanceStart = NSProcessInfo.processInfo.systemUptime;
        self->_nextLaunch = self->_performanceStart + 0.2;
        [self setPeriod:1.0 / 60];
        dispatch_resume(self->_clock);
    });
}

- (void)setPeriod:(NSTimeInterval)period {
    if (_period == period) return;
    _period = period;
    uint64_t nanoseconds = (uint64_t)(period * NSEC_PER_SEC);
    dispatch_source_set_timer(_clock, dispatch_time(DISPATCH_TIME_NOW, nanoseconds), nanoseconds,
                              period < 0.02 ? NSEC_PER_MSEC : NSEC_PER_MSEC * 8);
}

- (void)setFrameOptions:(DFRFrameOptions)options {
    dispatch_async(captureWorkQueue(), ^{
        if (self->_frameOptions == options) return;
        self->_frameOptions = options;
        [self boostOnCaptureQueue];
    });
}

- (void)boost {
    dispatch_async(captureWorkQueue(), ^{ [self boostOnCaptureQueue]; });
}

- (void)measureInteractionFrom:(NSTimeInterval)start {
    if (!_logPerformance) return;
    dispatch_async(captureWorkQueue(), ^{
        self->_interactionStart = start;
        self->_interactionSamples = self->_interactionChanges = 0;
        self->_interactionFirstChange = 0;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_MSEC * 500), captureWorkQueue(), ^{
            if (self->_interactionStart != start || !self->_clock) return;
            double elapsed = NSProcessInfo.processInfo.systemUptime - start;
            double firstChange = self->_interactionFirstChange;
            NSLog(@"TouchBarPerf vertical input source-samples-fps=%.1f changed-frames=%lu first-change-ms=%.1f",
                  self->_interactionSamples / elapsed, (unsigned long)self->_interactionChanges,
                  firstChange > 0 ? (firstChange - start) * 1000 : -1);
            self->_interactionStart = 0;
        });
    });
}

- (void)boostOnCaptureQueue {
    if (!_clock) return;
    if (_period > 0.02) _nextLaunch = 0;
    _activeUntil = NSProcessInfo.processInfo.systemUptime + 0.7;
    [self requestFrame];
}

- (void)requestFrame {
    if (!_clock) return;
    const NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    const BOOL active = _continuousProbe || (!_receivedFrame && !_failures) || now < _activeUntil;
    [self setPeriod:active ? 1.0 / 60 : 1.0 / 10];
    if (_logPerformance && now - _performanceStart >= 2) {
        NSTimeInterval elapsed = now - _performanceStart;
        NSLog(@"TouchBarPerf capture samples=%.1f changed=%.1f delivered=%.1f mode=%@ format=%@",
              _samples / elapsed, _changes / elapsed, _delivered / elapsed,
              active ? @"active" : @"idle", _usesPNG ? @"png" : @"bmp");
        _performanceStart = now;
        _samples = _changes = _delivered = 0;
    }
    if (now < _retryAfter || now + 0.001 < _nextLaunch) return;

    NSUInteger slot = CaptureSlots, pending = 0;
    for (NSUInteger index = 0; index < CaptureSlots; ++index) {
        NSTask *task = _tasks[index];
        if (!task) {
            if (slot == CaptureSlots) slot = index;
        } else {
            ++pending;
            if (now - _started[index] > 6 && task.isRunning) {
                _started[index] = now;
                [task terminate];
            }
        }
    }
    if (slot == CaptureSlots || (!active && pending)) return;
    _nextLaunch = _nextLaunch > 0 && now - _nextLaunch < _period ? _nextLaunch + _period : now + _period;
    const NSUInteger sequence = ++_sequence;
    NSURL *file = _files[slot];
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/sbin/screencapture"];
    // Uncompressed BMP avoids PNG compression in the system helper.
    task.arguments = @[@"-b", @"-x", @"-r", @"-t", _usesPNG ? @"png" : @"bmp", file.path];
    task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    __weak typeof(self) weakSelf = self;
    task.terminationHandler = ^(NSTask *finished) {
        dispatch_async(captureWorkQueue(), ^{
            [weakSelf completed:finished slot:slot sequence:sequence];
        });
    };
    _tasks[slot] = task;
    _started[slot] = now;
    if (![task launchAndReturnError:NULL]) {
        _tasks[slot] = nil;
        [self reportFailure:@"无法启动 macOS Touch Bar 截图工具"];
    }
}

- (void)completed:(NSTask *)task slot:(NSUInteger)slot sequence:(NSUInteger)sequence {
    if (!_clock || _tasks[slot] != task) return;
    _tasks[slot] = nil;
    NSURL *file = _files[slot];
    BOOL completed = task.terminationStatus == 0 && sequence > _newestSequence;
    DFRCaptureFrame *frame = completed
        ? [_decoder read:file options:_frameOptions] : nil;
    BOOL hasUnreadableFile = completed && !frame && !_usesPNG &&
        [NSFileManager.defaultManager fileExistsAtPath:file.path];
    [NSFileManager.defaultManager removeItemAtURL:file error:NULL];
    if (sequence <= _newestSequence) return;
    if (!frame) {
        ++_failures;
        if (hasUnreadableFile && ++_unreadableBMPs >= 3) {
            _usesPNG = YES;
            _failures = 0;
        }
        if (!_receivedFrame && _failures >= 8) {
            [self reportFailure:@"系统未返回 Touch Bar 画面"];
            return;
        }
        _retryAfter = NSProcessInfo.processInfo.systemUptime + MIN(_receivedFrame ? 1 : 0.35, 0.1 * _failures);
        return;
    }
    _newestSequence = sequence;
    _failures = 0;
    _unreadableBMPs = 0;
    _retryAfter = 0;
    _receivedFrame = YES;
    ++_samples;
    if (_interactionStart) ++_interactionSamples;
    if (frame != _lastSample) {
        if (_interactionStart) {
            ++_interactionChanges;
            if (!_interactionFirstChange) _interactionFirstChange = NSProcessInfo.processInfo.systemUptime;
        }
        _lastSample = frame;
        ++_changes;
        _activeUntil = NSProcessInfo.processInfo.systemUptime + 0.45;
    }
    _pendingFrame = frame;
    [self deliverLatest];
    if (_period < 0.02) [self requestFrame];
}

- (void)deliverLatest {
    if (_deliveryPending || !_pendingFrame) return;
    DFRCaptureFrame *frame = _pendingFrame;
    _pendingFrame = nil;
    _deliveryPending = YES;
    ++_delivered;
    dispatch_async(dispatch_get_main_queue(), ^{
        self->_delivery(self, frame, nil);
        dispatch_async(captureWorkQueue(), ^{
            self->_deliveryPending = NO;
            [self deliverLatest];
        });
    });
}

- (void)reportFailure:(NSString *)message {
    [self closeOnCaptureQueue];
    dispatch_async(dispatch_get_main_queue(), ^{ self->_delivery(self, nil, message); });
}

- (void)stop {
    dispatch_async(captureWorkQueue(), ^{ [self closeOnCaptureQueue]; });
}

- (void)stopAndWait {
    dispatch_sync(captureWorkQueue(), ^{ [self closeOnCaptureQueue]; });
}

- (void)closeOnCaptureQueue {
    if (!_clock) return;
    dispatch_source_cancel(_clock);
    _clock = nil;
    for (NSUInteger slot = 0; slot < CaptureSlots; ++slot) {
        NSTask *task = _tasks[slot];
        if (task.isRunning) [task terminate];
        _tasks[slot] = nil;
    }
    [NSFileManager.defaultManager removeItemAtURL:_directory error:NULL];
    _decoder = nil;
    _lastSample = _pendingFrame = nil;
}
@end

typedef struct {
    NSRect rect;
    CGFloat scale;
    CGFloat gap;
} DFRVerticalLayout;

@implementation DFRMirrorView {
    DFRStatusGetter _getStatus;
    DFRStatusSetter _setStatus;
    DFRScreenSizeGetter _getScreenSize;
    DFRMouseEventPoster _postMouseEvent;
    id _frame;
    CALayer *_desktopLayer;
    NSMutableArray<CALayer *> *_desktopTiles;
    CompactStrip _compactMap;
    CompactStrip _candidateMap;
    CompactStrip _dockGroups;
    CompactStrip _candidateGroups;
    CompactStripCuts _dockCuts;
    CompactStripCuts _candidateCuts;
    VerticalControls _verticalControls;
    VerticalControls _candidateVerticalControls;
    CompactStrip _visibleMap;
    VerticalStrip _verticalStrip;
    NSUInteger _buttonPlateRevision;
    BOOL _usesGlassButtonPlates;
    BOOL _verticalLayoutPending;
    DFRCaptureFrame *_verticalCandidateFrame;
    NSTimeInterval _verticalCandidatePixelsSince;
    NSTimeInterval _verticalCandidateLayoutSince;
    NSTimeInterval _verticalChangeSince;
    DFRVerticalStyle _verticalStyle;
    NSTimeInterval _nextCompactCheck;
    BOOL _removesBlackBackground;
    NSArray<DFRMirrorView *> *_dockOverlays;
    __weak DFRMirrorView *_frameSource;
    NSRange _dockRanges[3];
    CGFloat _dockScrollOffset;
    CGFloat _dockButtonSpacing;
    NSEvent *_dockPointerDown;
    CGFloat _dockPointerOffset;
    BOOL _dockViewportDragged;
    NSArray<CALayer *> *_rowLayers;
    PassportRows _passportRows;
    NSInteger _pressedRow;
    DFRMirrorPresentation _presentation;
    CGSize _frameSize;
    CGPoint _pressedPoint;
    CompactStripSpan _pressedVerticalScroll;
    CGPoint _verticalScrollSource;
    CGFloat _verticalScrollAnchorY;
    BOOL _touchDown;
    BOOL _enabledVirtualBar;
    DFRCaptureSession *_capture;
    DFRCaptureFrame *_presentedCapture;
    NSTimeInterval _nextCastBoost;
    PassportFrameEncoder *_encoder;
    id _encodedSources[PassportCastFormatCount];
    NSData *_encodedFrames[PassportCastFormatCount];
    DFRWideCastFrame *_wideSnapshot;
    CGRect _widePressedRect;
    CompactStripSpan _widePressedSpan;
    CGFloat _widePressedSourceWidth;
    CGPoint _widePressedPoint;
    BOOL _wideTouchDown;
    BOOL _encodingPassportFrame;
    NSTimeInterval _touchRefreshUntil;
    NSUInteger _frameCount;
    void (^_update)(NSString *, BOOL);
}

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _dockRanges[0] = NSMakeRange(0, NSNotFound);
        self.wantsLayer = YES;
        self.layer.backgroundColor = NSColor.blackColor.CGColor;
        _desktopLayer = [CALayer layer];
        _desktopTiles = [NSMutableArray array];
        [self.layer addSublayer:_desktopLayer];
    }
    return self;
}

- (DFRMirrorPresentation)presentation { return _presentation; }

- (void)setPresentation:(DFRMirrorPresentation)presentation {
    if (_presentation == presentation) return;
    [self resetPassportEncoder];
    [self endTouch];
    _presentation = presentation;
    [self clearVerticalCandidate];
    if (presentation == DFRMirrorPresentationVertical && _presentedCapture) {
        _verticalControls = _presentedCapture->verticalControls;
        _candidateVerticalControls = _verticalControls;
    }
    BOOL passport = presentation == DFRMirrorPresentationPassport;
    if (passport && !_rowLayers) {
        NSMutableArray *layers = [NSMutableArray arrayWithCapacity:PassportRowCount];
        for (NSInteger i = 0; i < PassportRowCount; ++i) {
            CALayer *row = [CALayer layer];
            [self.layer addSublayer:row];
            [layers addObject:row];
        }
        _rowLayers = [layers copy];
    }
    _desktopLayer.hidden = passport;
    for (CALayer *row in _rowLayers) {
        row.hidden = !passport;
        row.contents = passport ? _frame : nil;
    }
    [_capture boost];
    [self updateImageGeometry];
    DFRMirrorView *owner = _frameSource ?: self;
    [owner refreshFrameOptions];
}

- (BOOL)removesBlackBackground { return _removesBlackBackground; }

- (void)setRemovesBlackBackground:(BOOL)enabled {
    if (_removesBlackBackground == enabled) return;
    _removesBlackBackground = enabled;
    [(_frameSource ?: self) refreshFrameOptions];
}

- (BOOL)usesGlassButtonPlates { return _usesGlassButtonPlates; }

- (void)setUsesGlassButtonPlates:(BOOL)enabled {
    if (_usesGlassButtonPlates == enabled) return;
    _usesGlassButtonPlates = enabled;
    [(_frameSource ?: self) refreshFrameOptions];
    [self invalidateButtonPlates];
}

- (BOOL)stylesButtonPlates {
    if (_presentation == DFRMirrorPresentationVertical) return _verticalStyle.stylesButtonPlates;
    return _usesGlassButtonPlates;
}

- (void)refreshFrameOptions {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (DFRMirrorView *view in [@[self] arrayByAddingObjectsFromArray:_dockOverlays ?: @[]]) {
        view.layer.backgroundColor = view->_removesBlackBackground || view.stylesButtonPlates
            ? NSColor.clearColor.CGColor : NSColor.blackColor.CGColor;
    }
    [_capture setFrameOptions:[self frameOptions]];
    [self updateMatteLayers];
    [CATransaction commit];
}

- (void)updateMatteLayers {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self updateDesktopContentsFromCapture:_presentedCapture];
    for (DFRMirrorView *overlay in _dockOverlays)
        [overlay updateDesktopContentsFromCapture:_presentedCapture];
    [CATransaction commit];
}

- (DFRFrameOptions)requestedFrameOptions {
    if (self.stylesButtonPlates) {
        return DFRFrameMatte | (_presentation == DFRMirrorPresentationVertical
            ? DFRFrameButtonArtwork : DFRFrameFlatButtonArtwork);
    }
    return _removesBlackBackground ? DFRFrameMatte : 0;
}

- (DFRFrameOptions)frameOptions {
    DFRFrameOptions options = [self requestedFrameOptions];
    for (DFRMirrorView *overlay in _dockOverlays) options |= [overlay requestedFrameOptions];
    return options;
}

- (void)updateDesktopContentsFromCapture:(DFRCaptureFrame *)capture {
    const BOOL vertical = _presentation == DFRMirrorPresentationVertical;
    const BOOL styled = self.stylesButtonPlates && capture;
    id frame = _frame;
    if ((_removesBlackBackground || styled) && capture) {
        frame = (vertical ? capture->verticalMatte : nil) ?: capture->matte ?: frame;
    }
    if (!vertical && styled && capture->flatButtonArtwork) frame = capture->flatButtonArtwork;
    if (_presentation == DFRMirrorPresentationPassport) {
        for (CALayer *row in _rowLayers) {
            if (row.contents != frame) row.contents = frame;
        }
        return;
    }
    const uint64_t labels = _removesBlackBackground && _presentation == DFRMirrorPresentationVertical
        ? _verticalControls.bare_labels : 0;
    const BOOL matching = vertical && styled && capture->verticalButtonArtwork &&
        sameStrip(&_verticalControls.strip, &capture->verticalControls.strip);
    const uint64_t plates = matching ? _verticalControls.button_plates & capture->verticalControls.button_plates : 0;
    for (NSUInteger i = 0; i < _visibleMap.count; ++i) {
        CALayer *tile = _desktopTiles[i];
        id contents = plates & (UINT64_C(1) << i) ? capture->verticalButtonArtwork : frame;
        if (tile.contents != contents) tile.contents = contents;
        float opacity = labels & (UINT64_C(1) << i) ? 0.65 : 0;
        if (tile.shadowOpacity != opacity) {
            tile.shadowOpacity = opacity;
            tile.shadowRadius = 1;
            tile.shadowOffset = CGSizeMake(0, -1);
        }
    }
}

- (void)setDockOverlays:(NSArray<DFRMirrorView *> *)overlays {
    if ([_dockOverlays isEqualToArray:overlays]) return;
    [self endTouch];
    for (DFRMirrorView *previous in _dockOverlays) {
        [previous endTouch];
        previous->_frameSource = nil;
        [previous clearFrame];
    }
    _dockOverlays = [overlays copy];
    for (DFRMirrorView *overlay in _dockOverlays) {
        overlay->_frameSource = self;
        [overlay adoptDockFrame:_frame size:_frameSize layoutChanged:YES];
    }
    [self updateImageGeometry];
    [_capture setFrameOptions:[self frameOptions]];
    [self updateMatteLayers];
}

- (CompactStripSpan)sourceSpan:(NSUInteger)index {
    NSUInteger width = self.framePixelWidth;
    if (_presentation != DFRMirrorPresentationDock) return (CompactStripSpan){0, index == 0 ? width : 0};
    NSRange range = _dockRanges[index];
    NSUInteger start = MIN(range.location, width);
    return (CompactStripSpan){start, start + MIN(range.length, width - start)};
}

- (void)setDockRanges:(NSRange)first second:(NSRange)second third:(NSRange)third {
    if (NSEqualRanges(_dockRanges[0], first) && NSEqualRanges(_dockRanges[1], second) &&
        NSEqualRanges(_dockRanges[2], third)) return;
    _dockRanges[0] = first;
    _dockRanges[1] = second;
    _dockRanges[2] = third;
    _dockScrollOffset = 0;
    [self updateImageGeometry];
    [self.dockHeightPeer updateImageGeometry];
    DFRMirrorView *owner = _frameSource ?: self;
    [owner updateMatteLayers];
}

- (void)setDockSourceRange:(NSRange)range {
    NSRange empty = NSMakeRange(0, 0);
    [self setDockRanges:range second:empty third:empty];
}

- (CGFloat)selectedSourceWidth {
    CGFloat width = 0;
    for (NSUInteger i = 0; i < 3; ++i) {
        CompactStripSpan span = [self sourceSpan:i];
        width += span.end - span.start;
    }
    return width;
}

- (void)setDockHeightPeer:(DFRMirrorView *)peer {
    if (_dockHeightPeer == peer) return;
    _dockHeightPeer = peer;
    if (peer) [_desktopLayer removeAnimationForKey:@"dock-content"];
    [self updateImageGeometry];
}

@synthesize dockHeightPeer = _dockHeightPeer;

- (NSRange)dockSourceRange { return _dockRanges[0]; }
- (NSUInteger)framePixelWidth { return (NSUInteger)_frameSize.width; }
- (NSUInteger)compactPixelWidth { return _visibleMap.width; }
- (NSUInteger)dockButtonGapCount { return _visibleMap.count > 0 ? _visibleMap.count - 1 : 0; }

- (NSUInteger)dockPickerCloseEnd {
    return compact_strip_picker_close_end(&_dockGroups, self.framePixelWidth, (size_t)_frameSize.height);
}

- (void)setScrollsWideDockContent:(BOOL)enabled {
    if (_scrollsWideDockContent == enabled) return;
    _scrollsWideDockContent = enabled;
    _dockScrollOffset = 0;
    [self updateImageGeometry];
}

@synthesize scrollsWideDockContent = _scrollsWideDockContent;

- (CGFloat)dockButtonSpacing { return _dockButtonSpacing; }

- (void)setDockButtonSpacing:(CGFloat)spacing {
    if (_dockButtonSpacing == spacing) return;
    _dockButtonSpacing = spacing;
    [self updateImageGeometry];
    DFRMirrorView *owner = _frameSource ?: self;
    [owner updateMatteLayers];
}

- (CGFloat)buttonSpacingWidth {
    return _presentation == DFRMirrorPresentationDock ? _dockButtonSpacing * self.dockButtonGapCount : 0;
}

- (NSArray<NSValue *> *)dockButtonRectsForSize:(NSSize)size {
    if (_dockButtonSpacing <= 0 || !_visibleMap.width || _frameSize.height <= 0) return @[];
    CGFloat scale = size.height / _frameSize.height;
    CGFloat width = _visibleMap.width * scale + [self buttonSpacingWidth];
    CGFloat overflow = MAX(0, width - size.width);
    CGFloat x = overflow > 0 ? -MIN(_dockScrollOffset, overflow) : (size.width - width) / 2;
    NSRect bounds = NSMakeRect(0, 0, size.width, size.height);
    NSMutableArray<NSValue *> *rects = [NSMutableArray arrayWithCapacity:_visibleMap.count];
    for (NSUInteger i = 0; i < _visibleMap.count; ++i) {
        CompactStripSpan span = _visibleMap.spans[i];
        CGFloat length = (span.end - span.start) * scale;
        NSRect rect = NSIntersectionRect(bounds, NSMakeRect(x, 0, length, size.height));
        if (!NSIsEmptyRect(rect)) [rects addObject:[NSValue valueWithRect:rect]];
        x += length + _dockButtonSpacing;
    }
    return rects;
}

- (NSUInteger)compactWidthInDockRange:(NSRange)range {
    DFRMirrorView *owner = _frameSource ?: self;
    if (!owner->_compactMap.count) return range.length;
    return compact_strip_clip(&owner->_compactMap, range.location, NSMaxRange(range)).width;
}

- (DockStripSplit)dockSplitForLeftCapacity:(NSUInteger)leftCapacity rightCapacity:(NSUInteger)rightCapacity {
    return compact_strip_split_dock(&_dockGroups, &_compactMap, self.framePixelWidth, leftCapacity, rightCapacity);
}

- (CompactStripSpan)balancedDockTransfer:(DockStripBalance)layout {
    layout.source_height = (size_t)_frameSize.height;
    return compact_strip_balance_dock(&_compactMap, &_dockCuts, &layout);
}

- (void)adoptDockFrame:(id)frame size:(CGSize)size layoutChanged:(BOOL)changed {
    changed |= !CGSizeEqualToSize(_frameSize, size);
    _frameSize = size;
    _frame = frame;
    if (changed) [self updateImageGeometry];
}

- (BOOL)dockTouchActive {
    if (_touchDown || _wideTouchDown || _dockPointerDown) return YES;
    for (DFRMirrorView *overlay in _dockOverlays)
        if (overlay->_touchDown || overlay->_dockPointerDown) return YES;
    return NO;
}

- (CGFloat)independentDockScaleInBounds:(NSRect)bounds {
    if (!_visibleMap.width || _frameSize.height <= 0) return 0;
    CGFloat heightScale = NSHeight(bounds) / _frameSize.height;
    return _scrollsWideDockContent ? heightScale : MIN(NSWidth(bounds) / _visibleMap.width, heightScale);
}

- (NSRect)fittedImageRectInBounds:(NSRect)bounds {
    CGSize size = CGSizeMake(_visibleMap.width, _frameSize.height);
    if (size.width <= 0 || size.height <= 0) return NSZeroRect;
    CGFloat scale = MIN(NSWidth(bounds) / size.width, NSHeight(bounds) / size.height);
    if (_presentation == DFRMirrorPresentationDock) {
        scale = [self independentDockScaleInBounds:bounds];
        CGFloat peerScale = [self.dockHeightPeer independentDockScaleInBounds:self.dockHeightPeer.bounds];
        if (peerScale > 0) scale = MIN(scale, peerScale);
    }
    CGSize fitted = CGSizeMake(size.width * scale, size.height * scale);
    fitted.width += [self buttonSpacingWidth];
    CGFloat overflow = fitted.width - NSWidth(bounds);
    CGFloat x = _presentation == DFRMirrorPresentationDock && _scrollsWideDockContent && overflow > 0
        ? NSMinX(bounds) - MIN(_dockScrollOffset, overflow) : NSMidX(bounds) - fitted.width / 2;
    return NSMakeRect(x, NSMidY(bounds) - fitted.height / 2, fitted.width, fitted.height);
}

- (NSRect)fittedImageRect {
    if (_presentation == DFRMirrorPresentationVertical) return [self verticalLayoutInBounds:self.bounds].rect;
    return [self fittedImageRectInBounds:self.bounds];
}

- (DFRVerticalStyle)verticalStyle { return _verticalStyle; }

- (void)setVerticalStyle:(DFRVerticalStyle)style {
    if (style.referenceWidth == _verticalStyle.referenceWidth && style.contentWidth == _verticalStyle.contentWidth &&
        style.buttonScale == _verticalStyle.buttonScale && style.buttonSpacing == _verticalStyle.buttonSpacing &&
        style.buttonPlateScale == _verticalStyle.buttonPlateScale &&
        style.buttonPlateWidthLimit == _verticalStyle.buttonPlateWidthLimit &&
        style.stylesButtonPlates == _verticalStyle.stylesButtonPlates) return;
    BOOL changedPreparation = style.stylesButtonPlates != _verticalStyle.stylesButtonPlates;
    _verticalStyle = style;
    if (_presentation == DFRMirrorPresentationVertical) {
        [self updateImageGeometry];
        if (changedPreparation) [self refreshFrameOptions];
    }
}

- (CGFloat)verticalReferenceScale {
    CGFloat nativeWidth = _frameSize.height * (CompactStripVerticalWidthPercent / 100.0);
    return nativeWidth > 0 && _verticalStyle.referenceWidth > 0 ? _verticalStyle.referenceWidth / nativeWidth : 0;
}

- (NSSize)verticalButtonCanvasSize {
    if (_presentation != DFRMirrorPresentationVertical || !_verticalStrip.count) return NSZeroSize;
    CGFloat scale = [self verticalReferenceScale];
    if (scale <= 0) scale = 1;
    return NSMakeSize(_verticalStrip.width * scale,
                      _verticalStrip.height * scale + (_verticalStrip.count - 1) * _verticalStyle.buttonSpacing);
}

- (CGFloat)preferredVerticalHeight {
    return self.verticalButtonCanvasSize.height;
}

- (CGFloat)verticalWidthMultiplier {
    if (_frameSize.height <= 0) return 1;
    const uint64_t labels = _verticalControls.wide_labels | _verticalControls.bare_labels;
    size_t widest = 0;
    for (NSUInteger i = 0; i < _verticalControls.strip.count; ++i) {
        if (!(labels & (UINT64_C(1) << i))) continue;
        CompactStripSpan span = _verticalControls.strip.spans[i];
        widest = MAX(widest, span.end - span.start);
    }
    CGFloat standard = _frameSize.height * (CompactStripVerticalWidthPercent / 100.0);
    return MAX(1, MIN(widest, _frameSize.height * 3.25) / standard);
}

- (DFRVerticalLayout)verticalLayoutInBounds:(NSRect)bounds {
    NSSize canvas = self.verticalButtonCanvasSize;
    if (canvas.width <= 0 || canvas.height <= 0 || NSIsEmptyRect(bounds)) return (DFRVerticalLayout){0};
    CGFloat fit = MIN(1, MIN(NSWidth(bounds) / canvas.width, NSHeight(bounds) / canvas.height));
    CGFloat reference = [self verticalReferenceScale];
    CGFloat width = canvas.width * fit, height = canvas.height * fit;
    NSRect rect = NSMakeRect(NSMidX(bounds) - width / 2, NSMidY(bounds) - height / 2, width, height);
    return (DFRVerticalLayout){rect, (reference > 0 ? reference : 1) * fit, _verticalStyle.buttonSpacing * fit};
}

- (NSRect)verticalButtonCanvasRectForSize:(NSSize)size {
    return [self verticalLayoutInBounds:(NSRect){NSZeroPoint, size}].rect;
}

- (NSRect)verticalTileRectAtIndex:(NSUInteger)index layout:(DFRVerticalLayout)layout {
    VerticalStripTile row = _verticalStrip.tiles[index];
    return NSMakeRect(NSMinX(layout.rect) + row.x * layout.scale,
                      NSMaxY(layout.rect) - (row.top + row.height) * layout.scale - index * layout.gap,
                      row.width * layout.scale, row.height * layout.scale);
}

- (NSArray<NSValue *> *)verticalRectsForSize:(NSSize)size platesOnly:(BOOL)platesOnly {
    if (_presentation != DFRMirrorPresentationVertical) return @[];
    DFRVerticalLayout layout = [self verticalLayoutInBounds:NSMakeRect(0, 0, size.width, size.height)];
    if (NSIsEmptyRect(layout.rect)) return @[];
    NSMutableArray<NSValue *> *rects = [NSMutableArray arrayWithCapacity:_verticalStrip.count];
    for (NSUInteger i = 0; i < _verticalStrip.count; ++i) {
        if (platesOnly && !_verticalStrip.tiles[i].button_plate) continue;
        NSRect rect = [self verticalTileRectAtIndex:i layout:layout];
        [rects addObject:[NSValue valueWithRect:rect]];
    }
    return rects;
}

- (NSArray<NSValue *> *)verticalButtonRectsForSize:(NSSize)size {
    return [self verticalRectsForSize:size platesOnly:NO];
}

- (NSUInteger)buttonPlateRevision { return _buttonPlateRevision; }

- (void)invalidateButtonPlates {
    ++_buttonPlateRevision;
    if (self.buttonPlatesChanged) self.buttonPlatesChanged();
}

- (BOOL)hasButtonPlates {
    if (!self.stylesButtonPlates) return NO;
    DFRMirrorView *owner = _frameSource ?: self;
    DFRCaptureFrame *capture = owner->_presentedCapture;
    if (!capture) return NO;
    return _presentation == DFRMirrorPresentationVertical
        ? capture->verticalButtonArtwork != nil && _verticalControls.button_plates != 0
        : capture->flatButtonArtwork != nil;
}

static void projectButtonPlates(NSMutableArray<NSValue *> *rects, const VerticalControls *controls,
                                double start, double end, NSRect target, NSRect clip) {
    if (start >= end || NSIsEmptyRect(target)) return;
    const CGFloat scale = NSWidth(target) / (end - start);
    for (NSUInteger i = 0; i < controls->strip.count; ++i) {
        if (!(controls->button_plates & (UINT64_C(1) << i))) continue;
        CompactStripSpan plate = controls->strip.spans[i];
        double first = MAX(start, plate.start), last = MIN(end, plate.end);
        if (first >= last) continue;
        NSRect rect = NSMakeRect(NSMinX(target) + (first - start) * scale, NSMinY(target),
                                (last - first) * scale, NSHeight(target));
        rect = NSIntersectionRect(rect, clip);
        if (!NSIsEmptyRect(rect)) [rects addObject:[NSValue valueWithRect:rect]];
    }
}

static void separateHorizontalButtonPlates(NSMutableArray<NSValue *> *rects) {
    const CGFloat minimumGap = 3;
    for (NSUInteger i = 1; i < rects.count; ++i) {
        NSRect left = rects[i - 1].rectValue;
        NSRect right = rects[i].rectValue;
        CGFloat margin = (minimumGap - (NSMinX(right) - NSMaxX(left))) / 2;
        if (margin <= 0) continue;

        CGFloat leftTrim = MIN(margin, NSWidth(left) / 4);
        CGFloat rightTrim = MIN(margin, NSWidth(right) / 4);
        left.size.width -= leftTrim;
        right.origin.x += rightTrim;
        right.size.width -= rightTrim;
        rects[i - 1] = [NSValue valueWithRect:left];
        rects[i] = [NSValue valueWithRect:right];
    }
}

- (NSArray<NSValue *> *)buttonPlateRectsForSize:(NSSize)size {
    if (!self.hasButtonPlates || size.width <= 0 || size.height <= 0) return @[];
    if (_presentation == DFRMirrorPresentationVertical) return [self verticalRectsForSize:size platesOnly:YES];

    DFRMirrorView *owner = _frameSource ?: self;
    const VerticalControls *controls = &owner->_presentedCapture->verticalControls;
    NSRect bounds = (NSRect){NSZeroPoint, size};
    NSMutableArray<NSValue *> *rects = [NSMutableArray array];
    if (_presentation == DFRMirrorPresentationPassport) {
        for (NSUInteger i = 0; i < _passportRows.count; ++i) {
            CompactStripSpan span = _passportRows.spans[i];
            projectButtonPlates(rects, controls, span.start, span.end,
                                [self passportRowRect:i inBounds:bounds], bounds);
        }
    } else if (_visibleMap.width) {
        NSRect fitted = [self fittedImageRectInBounds:bounds];
        CGFloat x = NSMinX(fitted);
        const CGFloat scale = (NSWidth(fitted) - [self buttonSpacingWidth]) / _visibleMap.width;
        const CGFloat spacing = _presentation == DFRMirrorPresentationDock ? _dockButtonSpacing : 0;
        for (NSUInteger i = 0; i < _visibleMap.count; ++i) {
            CompactStripSpan span = _visibleMap.spans[i];
            CGFloat width = (span.end - span.start) * scale;
            projectButtonPlates(rects, controls, span.start, span.end,
                                NSMakeRect(x, NSMinY(fitted), width, NSHeight(fitted)), bounds);
            x += width + spacing;
        }
    }
    // Give adjacent glass surfaces a visible gap without moving artwork or hit regions.
    const BOOL dockZones = _presentation == DFRMirrorPresentationDock && _scrollsWideDockContent;
    if (_presentation == DFRMirrorPresentationHorizontal || dockZones) separateHorizontalButtonPlates(rects);
    return rects;
}

- (CGFloat)horizontalDockOverflow {
    if (_presentation != DFRMirrorPresentationDock || !_scrollsWideDockContent) return 0;
    return MAX(0, NSWidth([self fittedImageRect]) - NSWidth(self.bounds));
}

- (void)scrollDockTo:(CGFloat)offset {
    CGFloat next = MIN(MAX(offset, 0), [self horizontalDockOverflow]);
    if (_dockScrollOffset == next) return;
    _dockScrollOffset = next;
    [self layoutImageRebuildingStrip:NO];
    if (self.stylesButtonPlates) [self invalidateButtonPlates];
}

- (void)scrollWheel:(NSEvent *)event {
    if ([self horizontalDockOverflow] <= 0 || [self isTouchActive]) {
        [super scrollWheel:event];
        return;
    }
    CGFloat delta = fabs(event.scrollingDeltaX) > fabs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY;
    [self scrollDockTo:_dockScrollOffset - delta * (event.hasPreciseScrollingDeltas ? 1 : 14)];
}

- (CGFloat)compactLengthRatio {
    CGFloat segment = [self selectedSourceWidth];
    CGFloat length = _presentation == DFRMirrorPresentationVertical ? _verticalStrip.height : _visibleMap.width;
    return segment > 0 ? MIN(1, length / segment) : 1;
}

- (void)clearVerticalCandidate {
    _verticalLayoutPending = NO;
    _verticalCandidateFrame = nil;
    _verticalCandidatePixelsSince = 0;
    _verticalCandidateLayoutSince = 0;
    _verticalChangeSince = 0;
}

// macOS can publish several frames of the Control Strip sliding across the
// app region. Cropping those frames treats the overlapping buttons as a slider.
- (BOOL)acceptVerticalCapture:(DFRCaptureFrame *)frame resized:(BOOL)resized
                          now:(NSTimeInterval)now changed:(BOOL *)changed {
    const VerticalControls *controls = &frame->verticalControls;
    if (!controls->strip.count) {
        [self clearVerticalCandidate];
        _candidateVerticalControls = (VerticalControls){0};
        _verticalLayoutPending = _verticalControls.strip.count != 0;
        return NO;
    }
    const BOOL different = resized || !sameVerticalControls(controls, &_verticalControls);
    if (different && !resized && _verticalControls.strip.count) {
        const BOOL sameLayout = sameVerticalControls(controls, &_candidateVerticalControls);
        if (!_verticalChangeSince) _verticalChangeSince = now;
        if (!sameLayout) _verticalCandidateLayoutSince = now;
        if (frame != _verticalCandidateFrame) {
            _verticalCandidateFrame = frame;
            _verticalCandidatePixelsSince = now;
        }
        // Prefer a quiet image. Moving content can still settle on one
        // layout even if its pixels continue changing (for example, sliders).
        const BOOL quietPixels = now - _verticalCandidatePixelsSince >= 0.055;
        const BOOL stableMovingLayout = now - _verticalChangeSince >= 0.24 &&
            now - _verticalCandidateLayoutSince >= 0.08;
        if (_touchDown || !sameLayout || (!quietPixels && !stableMovingLayout)) {
            _candidateVerticalControls = *controls;
            _verticalLayoutPending = YES;
            return NO;
        }
    }
    [self clearVerticalCandidate];
    _candidateVerticalControls = *controls;
    *changed = different;
    if (different) {
        _verticalControls = *controls;
        _compactMap = _candidateMap = frame->strip;
        _dockCuts = _candidateCuts = frame->cuts;
    }
    return YES;
}

- (BOOL)updateCompactMap:(DFRCaptureFrame *)frame resized:(BOOL)resized {
    if (resized) {
        _compactMap = (CompactStrip){0};
        _candidateMap = (CompactStrip){0};
        _dockGroups = (CompactStrip){0};
        _candidateGroups = (CompactStrip){0};
        _dockCuts = (CompactStripCuts){0};
        _candidateCuts = (CompactStripCuts){0};
    }
    if (_presentation == DFRMirrorPresentationPassport) return NO;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (!resized && ([self dockTouchActive] || now < _nextCompactCheck)) return NO;
    _nextCompactCheck = now + (now < _touchRefreshUntil ? 0 : 0.1);
    CompactStrip groups = _presentation == DFRMirrorPresentationDock ? frame->groups : (CompactStrip){0};
    CompactStripCuts cuts = frame->cuts;
    CompactStrip measured = frame->strip;
    // Ignore a transient blank capture. Keep the previous geometry until
    // two samples agree on which visible regions the system is showing.
    if (measured.count && sameStrip(&measured, &_candidateMap) && sameStrip(&groups, &_candidateGroups)) {
        BOOL changed = !sameStrip(&measured, &_compactMap) || !sameStrip(&groups, &_dockGroups);
        BOOL stableCuts = sameCuts(&cuts, &_candidateCuts);
        BOOL changedCuts = stableCuts && !sameCuts(&cuts, &_dockCuts);
        _compactMap = measured;
        _dockGroups = groups;
        if (stableCuts) _dockCuts = cuts;
        else if (changed) _dockCuts = (CompactStripCuts){0};
        _candidateCuts = cuts;
        return changed || (changedCuts && _scrollsWideDockContent);
    }
    _candidateMap = measured;
    _candidateGroups = groups;
    _candidateCuts = cuts;
    return NO;
}

- (NSRect)passportRowRect:(NSUInteger)index inBounds:(NSRect)bounds {
    const CGSize canvas = CGSizeMake(TOUCHBAR_CAST_COLOR_WIDTH, TOUCHBAR_CAST_COLOR_HEIGHT);
    CGFloat zoom = MIN(NSWidth(bounds) / canvas.width, NSHeight(bounds) / canvas.height);
    CGRect row = passportRowRect(&_passportRows, index, (size_t)_frameSize.height, canvas,
                                PassportSideMargin, PassportVerticalMargin, PassportRowGap, 0);
    return NSMakeRect(NSMidX(bounds) - canvas.width * zoom / 2 + row.origin.x * zoom,
                      NSMidY(bounds) - canvas.height * zoom / 2 + row.origin.y * zoom,
                      row.size.width * zoom, row.size.height * zoom);
}

- (void)layoutPassportRows {
    for (NSUInteger i = 0; i < _rowLayers.count; ++i) {
        CALayer *layer = _rowLayers[i];
        layer.hidden = i >= _passportRows.count || _frameSize.width <= 0;
        if (layer.hidden) continue;
        CompactStripSpan span = _passportRows.spans[i];
        layer.contentsRect = CGRectMake(span.start / _frameSize.width, 0,
                                        (span.end - span.start) / _frameSize.width, 1);
        layer.frame = [self passportRowRect:i inBounds:self.bounds];
    }
}

- (void)resetPassportEncoder {
    _encoder = nil;
    _wideSnapshot = nil;
    _encodingPassportFrame = NO;
    for (NSUInteger format = 0; format < PassportCastFormatCount; ++format) {
        _encodedSources[format] = nil;
        _encodedFrames[format] = nil;
    }
}

- (NSData *)passportFrameWithFormat:(PassportCastFormat)format {
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (now >= _nextCastBoost) {
        _nextCastBoost = now + 0.4;
        [_capture boost];
    }
    id source = _frame;
    if (!source || !_presentedCapture || _frameSize.width < PassportRowCount || _frameSize.height <= 0) return nil;
    if (_encodingPassportFrame || _encodedSources[format] == source) return _encodedFrames[format];

    if (!_encoder) _encoder = [PassportFrameEncoder new];
    PassportFrameEncoder *encoder = _encoder;
    _encodingPassportFrame = YES;
    PassportRows rows = format == PassportCastWide ? _presentedCapture->wideRows : _passportRows;
    const CGSize sourceSize = _frameSize;

    __weak typeof(self) weakSelf = self;
    dispatch_async(passportEncodingQueue(), ^{
        NSData *frame = [encoder encode:(__bridge CGImageRef)source format:format rows:rows];
        dispatch_async(dispatch_get_main_queue(), ^{
            DFRMirrorView *view = weakSelf;
            if (!view || view->_encoder != encoder) return;
            view->_encodingPassportFrame = NO;
            view->_encodedSources[format] = source;
            view->_encodedFrames[format] = frame;
            if (format == PassportCastWide)
                view->_wideSnapshot = frame ? [[DFRWideCastFrame alloc] initWithPixels:frame rows:rows imageSize:sourceSize] : nil;
        });
    });
    return _encodedFrames[format];
}

- (NSData *)passportCastFrame { return [self passportFrameWithFormat:PassportCastMonochrome]; }

- (NSData *)passportColorCastFrame { return [self passportFrameWithFormat:PassportCastColor]; }

- (NSData *)passportWideCastFrame { return [self passportFrameWithFormat:PassportCastWide]; }
- (DFRWideCastFrame *)passportWideCastSnapshot {
    [self passportFrameWithFormat:PassportCastWide];
    return _wideSnapshot;
}

- (void)postWideTouch:(DFRWideTouchPhase)phase at:(CGPoint)point frame:(DFRWideCastFrame *)frame {
    if (phase == DFRWideTouchPhaseCancelled) {
        if (_wideTouchDown && _postMouseEvent) _postMouseEvent(NSEventTypeLeftMouseUp, _widePressedPoint);
        _wideTouchDown = NO;
        return;
    }
    if (!self.supportsVirtualTouchInput) return;
    const CGSize screen = _getScreenSize();
    if (screen.width <= 0 || screen.height <= 0) return;
    // Convert physical top-left pixel coordinates into the layout's bottom-left space.
    const CGPoint position = CGPointMake(point.x + 0.5, TOUCHBAR_CAST_WIDE_HEIGHT - point.y - 0.5);
    if (phase == DFRWideTouchPhaseBegan) {
        if ([self dockTouchActive] || !frame || !CGPreflightPostEventAccess() ||
            ![frame sourceRowAtPanelPoint:position rect:&_widePressedRect span:&_widePressedSpan]) return;
        _widePressedSourceWidth = frame.imageSize.width;
        _wideTouchDown = YES;
    } else if (!_wideTouchDown) return;

    const CGFloat insetX = (position.x - CGRectGetMinX(_widePressedRect)) / CGRectGetWidth(_widePressedRect);
    const CGFloat insetY = (position.y - CGRectGetMinY(_widePressedRect)) / CGRectGetHeight(_widePressedRect);
    const CGFloat rawX = _widePressedSpan.start + MIN(MAX(insetX, 0), 1) * (_widePressedSpan.end - _widePressedSpan.start);
    const CGFloat sourceX = MIN(rawX, _widePressedSpan.end - 0.5);
    _widePressedPoint = CGPointMake(sourceX / _widePressedSourceWidth * screen.width,
                                    MIN(MAX(insetY, 0), 1) * screen.height);
    const NSEventType type = phase == DFRWideTouchPhaseBegan ? NSEventTypeLeftMouseDown :
        phase == DFRWideTouchPhaseEnded ? NSEventTypeLeftMouseUp : NSEventTypeLeftMouseDragged;
    _postMouseEvent(type, _widePressedPoint);
    if (phase == DFRWideTouchPhaseEnded) _wideTouchDown = NO;
    const NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (phase != DFRWideTouchPhaseMoved || now >= _touchRefreshUntil - 0.35) {
        _touchRefreshUntil = now + 0.75;
        _nextCompactCheck = 0;
        [self requestInteractiveRefresh];
    }
}

- (void)updateImageGeometry {
    [self layoutImageRebuildingStrip:YES];
}

- (void)layoutImageRebuildingStrip:(BOOL)rebuild {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (_presentation == DFRMirrorPresentationPassport) {
        [self layoutPassportRows];
    } else {
        BOOL vertical = _presentation == DFRMirrorPresentationVertical;
        if (rebuild) {
            DFRMirrorView *owner = _frameSource ?: self;
            const size_t width = self.framePixelWidth;
            const CompactStrip full = {.spans = {{0, width}}, .count = width > 0, .width = width};
            const CompactStripSpan ranges[3] = {[self sourceSpan:0], [self sourceSpan:1], [self sourceSpan:2]};
            CompactStrip visible = compact_strip_select(owner->_compactMap.count ? &owner->_compactMap : &full, ranges);
            BOOL preparedVertical = vertical && owner->_verticalControls.strip.count;
            if (preparedVertical) {
                visible = owner->_verticalControls.strip;
            } else if (vertical || (_presentation == DFRMirrorPresentationDock && _dockButtonSpacing > 0)) {
                visible = compact_strip_refine(&visible, &owner->_dockCuts);
            }
            if (_presentation == DFRMirrorPresentationDock && !self.stylesButtonPlates && !_dockHeightPeer && _visibleMap.count && visible.count &&
                !sameStrip(&_visibleMap, &visible) && self.window.isVisible &&
                !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
                CATransition *fade = [CATransition animation];
                fade.type = kCATransitionFade;
                fade.duration = 0.12;
                [_desktopLayer addAnimation:fade forKey:@"dock-content"];
            }
            _visibleMap = visible;
            if (vertical) {
                CGFloat scale = [self verticalReferenceScale];
                CGFloat widthLimit = scale > 0 ? _verticalStyle.contentWidth / scale : INFINITY;
                CGFloat buttonScale = _verticalStyle.buttonScale > 0 ? _verticalStyle.buttonScale : 1;
                VerticalControls controls = preparedVertical ? owner->_verticalControls : (VerticalControls){.strip = visible};
                CGFloat plateScale = _verticalStyle.buttonPlateScale > 0 ? _verticalStyle.buttonPlateScale : 1;
                _verticalStrip = compact_strip_vertical_plate_layout(&controls, (size_t)_frameSize.height,
                    buttonScale, widthLimit, plateScale,
                    scale > 0 && _verticalStyle.buttonPlateWidthLimit > 0
                        ? _verticalStyle.buttonPlateWidthLimit / scale : widthLimit);
            }
        }
        DFRVerticalLayout verticalLayout = vertical ? [self verticalLayoutInBounds:self.bounds] : (DFRVerticalLayout){0};
        NSRect fitted = vertical ? verticalLayout.rect : [self fittedImageRect];
        BOOL scrollable = _presentation == DFRMirrorPresentationDock && _scrollsWideDockContent &&
                          NSWidth(fitted) > NSWidth(self.bounds);
        if (scrollable) {
            _dockScrollOffset = MAX(0, NSMinX(self.bounds) - NSMinX(fitted));
            if (!self.toolTip) self.toolTip = @"左右滚动或按住 Option 拖动查看其余按键";
        } else if (vertical && _verticalControls.native_scroll.end > _verticalControls.native_scroll.start) {
            if (!self.toolTip) self.toolTip = @"上下拖动排序按钮可查看更多选项";
        } else if (self.toolTip) self.toolTip = nil;
        CGSize size = fitted.size;
        CGRect layerBounds = CGRectMake(0, 0, size.width, size.height);
        CGPoint layerPosition = CGPointMake(NSMidX(fitted), NSMidY(fitted));
        if (!CGRectEqualToRect(_desktopLayer.bounds, layerBounds)) _desktopLayer.bounds = layerBounds;
        if (!CGPointEqualToPoint(_desktopLayer.position, layerPosition)) _desktopLayer.position = layerPosition;
        verticalLayout.rect = _desktopLayer.bounds;
        while (_desktopTiles.count < _visibleMap.count) {
            CALayer *tile = [CALayer layer];
            [_desktopLayer addSublayer:tile];
            [_desktopTiles addObject:tile];
        }
        CGFloat x = 0;
        CGFloat pixelWidth = _visibleMap.width ? (size.width - [self buttonSpacingWidth]) / _visibleMap.width : 0;
        for (NSUInteger i = 0; i < _desktopTiles.count; ++i) {
            CALayer *tile = _desktopTiles[i];
            if (rebuild) {
                tile.hidden = i >= _visibleMap.count || (vertical && i >= _verticalStrip.count);
                if (tile.hidden) { tile.contents = nil; continue; }
                CompactStripSpan span = _visibleMap.spans[i];
                tile.contentsRect = CGRectMake(span.start / _frameSize.width, 0,
                                                (span.end - span.start) / _frameSize.width, 1);
                tile.transform = vertical && !_verticalStrip.tiles[i].upright
                    ? CATransform3DMakeRotation(-M_PI_2, 0, 0, 1) : CATransform3DIdentity;
            }
            if (tile.hidden || i >= _visibleMap.count) continue;
            if (vertical) {
                VerticalStripTile row = _verticalStrip.tiles[i];
                NSRect rect = [self verticalTileRectAtIndex:i layout:verticalLayout];
                CGFloat width = row.artwork_width * verticalLayout.scale, height = NSHeight(rect);
                CGRect bounds = CGRectMake(0, 0, row.upright ? width : height, row.upright ? height : width);
                CGPoint position = CGPointMake(NSMidX(rect), NSMidY(rect));
                if (!CGRectEqualToRect(tile.bounds, bounds)) tile.bounds = bounds;
                if (!CGPointEqualToPoint(tile.position, position)) tile.position = position;
            } else {
                CompactStripSpan span = _visibleMap.spans[i];
                CGFloat width = pixelWidth * (span.end - span.start);
                tile.frame = CGRectMake(x, 0, width, size.height);
                x += width + (_presentation == DFRMirrorPresentationDock ? _dockButtonSpacing : 0);
            }
        }
    }
    if (rebuild) [self invalidateButtonPlates];
    [CATransaction commit];
}

- (void)layout {
    [super layout];
    [self layoutImageRebuildingStrip:NO];
    [self.dockHeightPeer layoutImageRebuildingStrip:NO];
}

- (void)startWithUpdate:(void (^)(NSString *, BOOL))update {
    [self stop];
    _update = [update copy];
    static void *dfr;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dfr = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/Versions/A/DFRFoundation",
                     RTLD_LAZY | RTLD_LOCAL);
    });
    if (!dfr) {
        [self fail:@"系统未提供 DFRFoundation"];
        return;
    }

    _getStatus = dlsym(dfr, "DFRGetStatus");
    _setStatus = dlsym(dfr, "DFRSetStatus");
    _getScreenSize = dlsym(dfr, "DFRGetScreenSize");
    _postMouseEvent = dlsym(dfr, "DFRFoundationPostEventWithMouseActivity");
    if (!_getStatus || !_setStatus) {
        [self fail:@"系统缺少 Touch Bar 状态接口"];
        return;
    }

    // Keep capture output private and remove it when the mirror session ends.
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"touchbar-lab.XXXXXX"];
    char *temporaryPath = strdup(path.fileSystemRepresentation);
    if (!temporaryPath || !mkdtemp(temporaryPath)) {
        free(temporaryPath);
        [self fail:@"无法创建 Touch Bar 取帧目录"];
        return;
    }
    NSURL *directory = [NSURL fileURLWithFileSystemRepresentation:temporaryPath isDirectory:YES relativeToURL:nil];
    free(temporaryPath);

    // The main style-2 bar created by DFRSetStatus contains the frontmost app
    // and Apple's Control Strip. Allocating a separate simulator can leave it blank.
    // The getter can continue to report virtual status after a previous session
    // ends. The setter changes this client's request, so use the hardware bit.
    _enabledVirtualBar = (_getStatus() & 1) == 0;
    if (_enabledVirtualBar) _setStatus(2);

    _update(@"正在连接系统 Touch Bar", NO);
    __weak typeof(self) weakSelf = self;
    _capture = [[DFRCaptureSession alloc] initWithDirectory:directory delivery:
        ^(DFRCaptureSession *session, DFRCaptureFrame *frame, NSString *error) {
            DFRMirrorView *view = weakSelf;
            if (!view || view->_capture != session) return;
            if (error) [view fail:error];
            else [view presentCapture:frame];
        }];
    [_capture startWithOptions:[self frameOptions]];
}

- (void)requestInteractiveRefresh { [_capture boost]; }

- (void)presentCapture:(DFRCaptureFrame *)decoded {
    if (!decoded) return;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    BOOL unchanged = _presentedCapture == decoded;
    id frame = decoded->image;
    CGImageRef image = (__bridge CGImageRef)frame;
    CGSize size = CGSizeMake(CGImageGetWidth(image), CGImageGetHeight(image));
    BOOL geometryChanged = !CGSizeEqualToSize(_frameSize, size);
    const BOOL vertical = _presentation == DFRMirrorPresentationVertical;
    BOOL compactChanged = NO;
    DFRCaptureFrame *previous = _presentedCapture;
    BOOL plateGeometryChanged = !previous || (vertical
        ? (decoded->verticalButtonArtwork != nil) != (previous->verticalButtonArtwork != nil)
        : (decoded->flatButtonArtwork != nil) != (previous->flatButtonArtwork != nil) ||
            (decoded->flatButtonArtwork && !sameVerticalControls(&decoded->verticalControls, &previous->verticalControls)));
    if (vertical && ![self acceptVerticalCapture:decoded resized:geometryChanged now:now changed:&compactChanged]) return;
    const BOOL passport = _presentation == DFRMirrorPresentationPassport;
    const BOOL rowsChanged = memcmp(&_passportRows, &decoded->rows, sizeof _passportRows) != 0;
    if (passport && rowsChanged && !geometryChanged && _touchDown) return;
    _presentedCapture = decoded;
    _passportRows = decoded->rows;
    if (geometryChanged) {
        [self endTouch];
        for (DFRMirrorView *overlay in _dockOverlays) [overlay endTouch];
    }
    _frame = frame;
    _frameSize = size;
    if (!vertical) compactChanged = [self updateCompactMap:decoded resized:geometryChanged];
    geometryChanged |= passport && rowsChanged;
    if (unchanged && !geometryChanged && !compactChanged && !plateGeometryChanged) return;
    if (!unchanged && self.nativeContentChanged) self.nativeContentChanged();
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (DFRMirrorView *overlay in _dockOverlays)
        [overlay adoptDockFrame:frame size:size layoutChanged:geometryChanged || compactChanged];
    if (geometryChanged || compactChanged) {
        [self updateImageGeometry];
        [self.dockHeightPeer updateImageGeometry];
    }
    [self updateMatteLayers];
    if (plateGeometryChanged) {
        if (self.stylesButtonPlates && !geometryChanged && !compactChanged) [self invalidateButtonPlates];
        for (DFRMirrorView *overlay in _dockOverlays)
            if (overlay.stylesButtonPlates && !geometryChanged && !compactChanged) [overlay invalidateButtonPlates];
    }
    if ((geometryChanged || compactChanged) && self.compactLayoutChanged) self.compactLayoutChanged();
    [CATransaction commit];
    ++_frameCount;
    if (_frameCount == 1) {
        NSLog(@"Touch Bar Lab: received first system Touch Bar frame, virtual=%d", _enabledVirtualBar);
        _update(@"系统 Touch Bar · 实时画面", YES);
    }
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)needsPanelToBecomeKey { return NO; }
- (BOOL)mouseDownCanMoveWindow { return NO; }

- (BOOL)isTouchActive { return [self dockTouchActive]; }

- (BOOL)supportsVirtualTouchInput {
    DFRMirrorView *owner = _frameSource ?: self;
    return owner->_enabledVirtualBar && owner->_postMouseEvent && owner->_getScreenSize;
}

- (void)postTouchForEvent:(NSEvent *)event {
    DFRMirrorView *owner = _frameSource ?: self;
    if (!self.supportsVirtualTouchInput || !_frame || owner->_wideTouchDown) return;

    CGSize screenSize = owner->_getScreenSize();
    NSPoint location = [self convertPoint:event.locationInWindow fromView:nil];
    if (screenSize.width <= 0 || screenSize.height <= 0) return;
    BOOL vertical = _presentation == DFRMirrorPresentationVertical;
    DFRVerticalLayout verticalLayout = vertical ? [self verticalLayoutInBounds:self.bounds] : (DFRVerticalLayout){0};
    NSRect fitted = vertical ? verticalLayout.rect : [self fittedImageRect];
    BOOL passport = _presentation == DFRMirrorPresentationPassport;
    if (passport) {
        if (event.type == NSEventTypeLeftMouseDown) {
            if (_touchDown) return;
            _pressedRow = NSNotFound;
            for (NSUInteger i = 0; i < _passportRows.count; ++i) {
                if (NSPointInRect(location, _rowLayers[i].frame)) { _pressedRow = i; break; }
            }
        }
        if (_pressedRow == NSNotFound || (NSUInteger)_pressedRow >= _passportRows.count) return;
        fitted = _rowLayers[_pressedRow].frame;
    }
    if (NSIsEmptyRect(fitted)) return;
    if (event.type == NSEventTypeLeftMouseDown) {
        if (_touchDown || (vertical && _verticalLayoutPending) ||
            !NSPointInRect(location, fitted) || !CGPreflightPostEventAccess()) return;
    } else if (!_touchDown) {
        return;
    }

    CGFloat x = MIN(MAX((location.x - NSMinX(fitted)) / NSWidth(fitted), 0), 1);
    CGFloat y = MIN(MAX((location.y - NSMinY(fitted)) / NSHeight(fitted), 0), 1);
    BOOL sourceHit = YES;
    if (passport) {
        const CompactStripSpan span = _passportRows.spans[_pressedRow];
        x = (span.start + x * (span.end - span.start)) / _frameSize.width;
    } else if (vertical) {
        double sourceX = 0, sourceY = 0;
        CGFloat scale = verticalLayout.scale;
        if (event.type != NSEventTypeLeftMouseDown && _pressedVerticalScroll.end > _pressedVerticalScroll.start) {
            // Swipe across the native horizontal scroll view while the vertical tiles stay in place.
            CGFloat dx = (_verticalScrollAnchorY - location.y) / scale;
            sourceX = MAX(_pressedVerticalScroll.start, MIN(_verticalScrollSource.x + dx, _pressedVerticalScroll.end - 1));
            sourceY = _verticalScrollSource.y;
        } else {
            sourceHit = compact_strip_vertical_spaced_source(&_verticalStrip, verticalLayout.gap / scale,
                             x * _verticalStrip.width, (1 - y) * NSHeight(fitted) / scale, &sourceX, &sourceY);
            if (sourceHit && event.type == NSEventTypeLeftMouseDown) {
                CompactStripSpan scroll = _verticalControls.native_scroll;
                _pressedVerticalScroll = sourceX >= scroll.start && sourceX < scroll.end ? scroll : (CompactStripSpan){0};
                _verticalScrollSource = CGPointMake(sourceX, sourceY);
                _verticalScrollAnchorY = location.y;
            }
        }
        if (!sourceHit && event.type != NSEventTypeLeftMouseUp) return;
        x = sourceX / _frameSize.width;
        y = sourceY;
    } else if (_presentation == DFRMirrorPresentationDock && _dockButtonSpacing > 0) {
        double sourceX = 0;
        CGFloat scale = NSHeight(fitted) / _frameSize.height;
        sourceHit = compact_strip_spaced_source_x(&_visibleMap, scale, _dockButtonSpacing,
                                                 x * NSWidth(fitted), &sourceX);
        if (!sourceHit && event.type != NSEventTypeLeftMouseUp) return;
        x = sourceX / _frameSize.width;
    } else {
        x = compact_strip_source_x(&_visibleMap, x * _visibleMap.width) / _frameSize.width;
    }
    if (event.type == NSEventTypeLeftMouseDown) _touchDown = YES;
    if (sourceHit) _pressedPoint = CGPointMake(x * screenSize.width, y * screenSize.height);
    owner->_postMouseEvent(event.type, _pressedPoint);
    if (event.type == NSEventTypeLeftMouseUp) {
        _touchDown = NO;
        _pressedVerticalScroll = (CompactStripSpan){0};
    }
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (event.type != NSEventTypeLeftMouseDragged || now >= owner->_touchRefreshUntil - 0.35) {
        owner->_touchRefreshUntil = now + 0.75;
        owner->_nextCompactCheck = 0;
        if (vertical && event.type == NSEventTypeLeftMouseUp)
            [owner->_capture measureInteractionFrom:now];
        [owner requestInteractiveRefresh];
    }
}

- (void)mouseDown:(NSEvent *)event {
    if (self.window.movable && (event.modifierFlags & NSEventModifierFlagOption)) {
        [self.window performWindowDragWithEvent:event];
        return;
    }
    if ([self horizontalDockOverflow] > 0 && (event.modifierFlags & NSEventModifierFlagOption)) {
        _dockPointerDown = event;
        _dockPointerOffset = _dockScrollOffset;
        _dockViewportDragged = NO;
        return;
    }
    [self postTouchForEvent:event];
}
- (void)mouseDragged:(NSEvent *)event {
    if (!_dockPointerDown) { [self postTouchForEvent:event]; return; }
    CGFloat dx = event.locationInWindow.x - _dockPointerDown.locationInWindow.x;
    if (!_dockViewportDragged && fabs(dx) < 4) return;
    _dockViewportDragged = YES;
    [self scrollDockTo:_dockPointerOffset - dx];
}

- (void)mouseUp:(NSEvent *)event {
    if (_dockPointerDown) {
        NSEvent *down = _dockPointerDown;
        _dockPointerDown = nil;
        if (_dockViewportDragged) return;
        [self postTouchForEvent:down];
    }
    [self postTouchForEvent:event];
}

- (void)fail:(NSString *)message {
    NSLog(@"Touch Bar Lab: %@", message);
    void (^callback)(NSString *, BOOL) = _update;
    [self stop];
    if (callback) callback(message, NO);
}

- (void)endTouch {
    [self postWideTouch:DFRWideTouchPhaseCancelled at:CGPointZero frame:nil];
    _dockPointerDown = nil;
    _pressedVerticalScroll = (CompactStripSpan){0};
    if (_touchDown) {
        DFRMirrorView *owner = _frameSource ?: self;
        if (owner->_postMouseEvent) owner->_postMouseEvent(NSEventTypeLeftMouseUp, _pressedPoint);
        _touchDown = NO;
    }
}

- (void)stopCapture {
    for (DFRMirrorView *overlay in _dockOverlays) [overlay endTouch];
    [self endTouch];
    [_capture stop];
    _capture = nil;
    if (_enabledVirtualBar) {
        _setStatus(0);
        _enabledVirtualBar = NO;
    }
}

- (void)clearFrame {
    [self resetPassportEncoder];
    _frame = nil;
    _presentedCapture = nil;
    _passportRows = (PassportRows){0};
    _dockScrollOffset = 0;
    _compactMap = (CompactStrip){0};
    _candidateMap = (CompactStrip){0};
    _dockGroups = (CompactStrip){0};
    _candidateGroups = (CompactStrip){0};
    _dockCuts = (CompactStripCuts){0};
    _candidateCuts = (CompactStripCuts){0};
    _verticalControls = (VerticalControls){0};
    _candidateVerticalControls = (VerticalControls){0};
    _visibleMap = (CompactStrip){0};
    _verticalStrip = (VerticalStrip){0};
    [self clearVerticalCandidate];
    [self invalidateButtonPlates];
    for (CALayer *tile in _desktopTiles) tile.contents = nil;
    for (CALayer *row in _rowLayers) row.contents = nil;
    _frameSize = CGSizeZero;
}

- (void)stop {
    [self stopCapture];
    [self clearFrame];
    for (DFRMirrorView *overlay in _dockOverlays) [overlay clearFrame];
    _nextCastBoost = 0;
    _touchRefreshUntil = 0;
    _frameCount = 0;
    _update = nil;
}

- (void)shutdown {
    // The AppKit termination callback ends the process immediately afterward.
    // Finish file and child-process cleanup before returning in this one path.
    [_capture stopAndWait];
    [self stop];
}

- (void)dealloc {
    [self stopCapture];
}
@end
