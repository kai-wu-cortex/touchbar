#import "DFRMirror.h"
#import "CompactStrip.h"
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>

typedef int (*DFRStatusGetter)(void);
typedef void (*DFRStatusSetter)(int);
typedef CGSize (*DFRScreenSizeGetter)(void);
typedef void (*DFRMouseEventPoster)(NSEventType, CGPoint);

enum { PassportRowCount = 6, CaptureSlots = 2 };

// Clear only near-black pixels connected to the outer edge. Dark detail
// enclosed by a button remains visible, as do colored icons and labels.
static void visitBackdrop(uint32_t index, uint8_t *pixels, uint32_t *queue, size_t *tail) {
    uint8_t *pixel = pixels + (size_t)index * 4;
    if (!pixel[3] || MAX(MAX(pixel[0], pixel[1]), pixel[2]) > 14) return;
    memset(pixel, 0, 4);
    queue[(*tail)++] = index;
}

static CGImageRef copyWithoutBackdrop(CGImageRef frame) {
    const size_t width = CGImageGetWidth(frame), height = CGImageGetHeight(frame);
    if (!width || !height || width > UINT32_MAX / height) return NULL;
    const size_t count = width * height;
    uint32_t *queue = malloc(count * sizeof *queue);
    if (!queue) return NULL;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, width * 4, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!context) { free(queue); return NULL; }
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
    free(queue);
    return result;
}

static CompactStrip measureStrip(CGImageRef image) {
    size_t width = CGImageGetWidth(image), height = CGImageGetHeight(image);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef canvas = CGBitmapContextCreate(NULL, width, height, 8, width * 4, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!canvas) return (CompactStrip){0};
    CGContextDrawImage(canvas, CGRectMake(0, 0, width, height), image);
    CompactStrip strip = compact_strip_find(CGBitmapContextGetData(canvas), width, height, width * 4);
    CGContextRelease(canvas);
    return strip;
}

static BOOL sameStrip(const CompactStrip *a, const CompactStrip *b) {
    return a->count == b->count && memcmp(a->spans, b->spans, a->count * sizeof a->spans[0]) == 0;
}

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
    CompactStrip _visibleMap;
    NSTimeInterval _nextCompactCheck;
    id _matteFrame;
    BOOL _removesBlackBackground;
    __weak DFRMirrorView *_dockPartner;
    __weak DFRMirrorView *_frameSource;
    CGFloat _split;
    NSArray<CALayer *> *_rowLayers;
    CGFloat _rowCuts[PassportRowCount + 1];
    NSInteger _pressedRow;
    NSTimeInterval _nextRowCheck;
    DFRMirrorPresentation _presentation;
    CGSize _frameSize;
    CGPoint _pressedPoint;
    BOOL _touchDown;
    BOOL _enabledVirtualBar;
    dispatch_source_t _timer;
    NSTask *_captures[CaptureSlots];
    NSTimeInterval _captureStartedAt[CaptureSlots];
    NSURL *_directory;
    NSUInteger _captureSequence;
    NSUInteger _lastPresentedSequence;
    NSUInteger _consecutiveFailures;
    NSUInteger _frameCount;
    void (^_update)(NSString *, BOOL);
}

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _split = 0.5;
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
    [self endTouch];
    _presentation = presentation;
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
    _nextRowCheck = 0;
    if (passport && _frame) [self updateRowCuts:(__bridge CGImageRef)_frame];
    [self updateImageGeometry];
    DFRMirrorView *owner = _frameSource ?: self;
    [owner updateMatteLayers];
}

- (BOOL)removesBlackBackground { return _removesBlackBackground; }

- (void)setRemovesBlackBackground:(BOOL)enabled {
    if (_removesBlackBackground == enabled) return;
    _removesBlackBackground = enabled;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.layer.backgroundColor = enabled ? NSColor.clearColor.CGColor : NSColor.blackColor.CGColor;
    DFRMirrorView *owner = _frameSource ?: self;
    [owner updateMatteLayers];
    [CATransaction commit];
}

- (void)updateMatteLayers {
    DFRMirrorView *partner = _dockPartner;
    const BOOL partnerNeedsMatte = partner && partner->_removesBlackBackground;
    id frame = _frame;
    if (frame && !_matteFrame && (_removesBlackBackground || partnerNeedsMatte)) {
        _matteFrame = (__bridge_transfer id)copyWithoutBackdrop((__bridge CGImageRef)frame);
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self updateDesktopContents:_removesBlackBackground ? (_matteFrame ?: frame) : frame];
    [partner updateDesktopContents:partnerNeedsMatte ? (_matteFrame ?: frame) : frame];
    [CATransaction commit];
}

- (void)updateDesktopContents:(id)frame {
    if (_presentation == DFRMirrorPresentationPassport) return;
    for (NSUInteger i = 0; i < _visibleMap.count; ++i) _desktopTiles[i].contents = frame;
}

- (void)setDockPartner:(DFRMirrorView *)partner {
    if (_dockPartner == partner) return;
    DFRMirrorView *previous = _dockPartner;
    [self endTouch];
    [previous endTouch];
    if (previous) {
        previous->_frameSource = nil;
        [previous clearFrame];
    }
    _dockPartner = partner;
    if (partner) {
        partner->_frameSource = self;
        partner.presentation = DFRMirrorPresentationDockRight;
        [self updateDockSplit];
        [partner adoptDockFrame:_frame size:_frameSize split:_split layoutChanged:YES];
    }
    [self updateImageGeometry];
    [self updateMatteLayers];
}

- (CGRect)sourceSegment {
    if (_presentation == DFRMirrorPresentationDockLeft) return CGRectMake(0, 0, _split, 1);
    if (_presentation == DFRMirrorPresentationDockRight) return CGRectMake(_split, 0, 1 - _split, 1);
    return CGRectMake(0, 0, 1, 1);
}

- (void)adoptDockFrame:(id)frame size:(CGSize)size split:(CGFloat)split layoutChanged:(BOOL)changed {
    changed |= !CGSizeEqualToSize(_frameSize, size) || _split != split;
    _frameSize = size;
    _split = split;
    _frame = frame;
    if (changed) [self updateImageGeometry];
}

- (void)updateDockSplit {
    CGImageRef image = (__bridge CGImageRef)_frame;
    if (!image || _frameSize.width < PassportRowCount) return;
    [self updateRowCuts:image];
    _split = _rowCuts[PassportRowCount / 2] / _frameSize.width;
}

- (NSRect)fittedImageRect {
    BOOL vertical = _presentation == DFRMirrorPresentationVertical;
    CGSize size = vertical ? CGSizeMake(_frameSize.height, _visibleMap.width)
                           : CGSizeMake(_visibleMap.width, _frameSize.height);
    if (size.width <= 0 || size.height <= 0) return NSZeroRect;
    CGFloat scale = MIN(NSWidth(self.bounds) / size.width, NSHeight(self.bounds) / size.height);
    CGSize fitted = CGSizeMake(size.width * scale, size.height * scale);
    return NSMakeRect(NSMidX(self.bounds) - fitted.width / 2, NSMidY(self.bounds) - fitted.height / 2,
                      fitted.width, fitted.height);
}

- (CGFloat)compactLengthRatio {
    CGFloat segment = _frameSize.width * [self sourceSegment].size.width;
    return segment > 0 ? MIN(1, _visibleMap.width / segment) : 1;
}

- (BOOL)updateCompactMap:(CGImageRef)image resized:(BOOL)resized {
    if (resized) {
        _compactMap = (CompactStrip){0};
        _candidateMap = (CompactStrip){0};
    }
    if (_presentation == DFRMirrorPresentationPassport) return NO;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    DFRMirrorView *partner = _dockPartner;
    if (!resized && (_touchDown || (partner && partner->_touchDown) || now < _nextCompactCheck)) return NO;
    _nextCompactCheck = now + 0.1;
    CompactStrip measured = measureStrip(image);
    // Ignore a transient blank capture. Keep the previous geometry until
    // two samples agree on which visible regions the system is showing.
    if (measured.count && sameStrip(&measured, &_candidateMap) && !sameStrip(&measured, &_compactMap)) {
        _compactMap = measured;
        return YES;
    }
    _candidateMap = measured;
    return NO;
}

// Prefer dark separators near evenly spaced cuts. This keeps labels and small
// controls together when possible; wide items can span adjacent rows.
- (void)updateRowCuts:(CGImageRef)image {
    size_t width = CGImageGetWidth(image);
    size_t height = CGImageGetHeight(image);
    if (width < PassportRowCount || height == 0) return;

    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, width * 4,
                                                colorSpace, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(colorSpace);
    _rowCuts[0] = 0;
    _rowCuts[PassportRowCount] = width;
    if (!context) {
        for (NSInteger i = 1; i < PassportRowCount; ++i) _rowCuts[i] = width * i / PassportRowCount;
        return;
    }
    CGContextDrawImage(context, CGRectMake(0, 0, width, height), image);
    const uint8_t *pixels = CGBitmapContextGetData(context);
    const NSInteger span = width / PassportRowCount;
    const NSInteger radius = MAX(1, span / 3);
    const NSInteger minSpan = MAX(1, span * 2 / 3);
    const NSInteger maxSpan = (NSInteger)ceil((CGFloat)width / PassportRowCount * 4 / 3);
    for (NSInteger i = 1; i < PassportRowCount; ++i) {
        const NSInteger center = width * i / PassportRowCount;
        const NSInteger remaining = PassportRowCount - i;
        const NSInteger previous = _rowCuts[i - 1];
        const NSInteger minCut = MAX(previous + minSpan, (NSInteger)width - remaining * maxSpan);
        const NSInteger maxCut = MIN(previous + maxSpan, (NSInteger)width - remaining * minSpan);
        NSInteger best = MIN(MAX(center, minCut), maxCut);
        NSInteger bestScore = NSIntegerMax;
        for (NSInteger x = MAX(minCut, center - radius); x <= MIN(maxCut, center + radius); ++x) {
            NSInteger score = labs(x - center);
            for (size_t y = 0; y < height; y += 2) {
                const uint8_t *pixel = pixels + (y * width + x) * 4;
                score += MAX(pixel[0], MAX(pixel[1], pixel[2]));
            }
            if (score < bestScore) { bestScore = score; best = x; }
        }
        _rowCuts[i] = best;
    }
    CGContextRelease(context);
}

- (void)layoutPassportRows {
    if (_frameSize.width <= 0 || _rowCuts[PassportRowCount] != _frameSize.width) return;
    CGFloat widest = 0;
    for (NSInteger i = 0; i < PassportRowCount; ++i) widest = MAX(widest, _rowCuts[i + 1] - _rowCuts[i]);
    CGFloat gap = 7;
    CGFloat height = MAX(0, NSHeight(self.bounds) - gap * (PassportRowCount - 1));
    CGFloat scale = MIN(NSWidth(self.bounds) / widest, height / (PassportRowCount * _frameSize.height));
    CGFloat rowHeight = scale * _frameSize.height;
    CGFloat top = NSMidY(self.bounds) + (rowHeight * PassportRowCount + gap * (PassportRowCount - 1)) / 2;
    for (NSInteger i = 0; i < PassportRowCount; ++i) {
        CGFloat width = _rowCuts[i + 1] - _rowCuts[i];
        CALayer *layer = _rowLayers[i];
        layer.contentsRect = CGRectMake(_rowCuts[i] / _frameSize.width, 0, width / _frameSize.width, 1);
        layer.frame = CGRectMake(NSMinX(self.bounds), top - rowHeight, width * scale, rowHeight);
        top -= rowHeight + gap;
    }
}

- (CGImageRef)passportSourceImage {
    CGImageRef image = (__bridge CGImageRef)_frame;
    if (!image) return NULL;
    const size_t sourceWidth = CGImageGetWidth(image), sourceHeight = CGImageGetHeight(image);
    if (sourceWidth < PassportRowCount || sourceHeight == 0) return NULL;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (_rowCuts[PassportRowCount] != sourceWidth ||
        (_presentation != DFRMirrorPresentationPassport && now >= _nextRowCheck)) {
        [self updateRowCuts:image];
        _nextRowCheck = now + 1;
    }

    return image;
}

- (NSData *)passportCastFrame {
    CGImageRef image = [self passportSourceImage];
    if (!image) return nil;
    const size_t sourceHeight = CGImageGetHeight(image);

    const int width = TOUCHBAR_CAST_WIDTH, height = TOUCHBAR_CAST_HEIGHT;
    const CGFloat margin = 3, gap = 2;
    CGFloat widest = 0;
    for (NSInteger row = 0; row < PassportRowCount; ++row)
        widest = MAX(widest, _rowCuts[row + 1] - _rowCuts[row]);
    CGFloat scale = MIN((width - 2 * margin) / widest,
                        (height - 2 * margin - gap * (PassportRowCount - 1)) /
                        (PassportRowCount * sourceHeight));
    CGFloat rowHeight = sourceHeight * scale;
    CGFloat top = (height + rowHeight * PassportRowCount + gap * (PassportRowCount - 1)) / 2;
    CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
    CGContextRef canvas = CGBitmapContextCreate(NULL, width, height, 8, width, gray, (CGBitmapInfo)kCGImageAlphaNone);
    CGColorSpaceRelease(gray);
    if (!canvas) return nil;
    CGContextSetGrayFillColor(canvas, 0, 1);
    CGContextFillRect(canvas, CGRectMake(0, 0, width, height));
    CGContextSetInterpolationQuality(canvas, kCGInterpolationMedium);
    for (NSInteger row = 0; row < PassportRowCount; ++row) {
        CGFloat span = _rowCuts[row + 1] - _rowCuts[row];
        CGImageRef slice = CGImageCreateWithImageInRect(image,
            CGRectMake(_rowCuts[row], 0, span, sourceHeight));
        if (slice) {
            CGContextDrawImage(canvas, CGRectMake(margin, top - rowHeight, span * scale, rowHeight), slice);
            CGImageRelease(slice);
        }
        top -= rowHeight + gap;
    }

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

- (NSData *)passportColorCastFrame {
    CGImageRef image = [self passportSourceImage];
    if (!image) return nil;

    const int width = TOUCHBAR_CAST_COLOR_WIDTH, height = TOUCHBAR_CAST_COLOR_HEIGHT;
    const CGFloat margin = 6, verticalMargin = 10;
    const CGFloat slot = (height - 2 * verticalMargin) / PassportRowCount;
    const size_t sourceHeight = CGImageGetHeight(image);
    CGFloat widest = 0;
    for (NSInteger row = 0; row < PassportRowCount; ++row)
        widest = MAX(widest, _rowCuts[row + 1] - _rowCuts[row]);
    const CGFloat scale = MIN((width - 2 * margin) / widest, (slot - 2) / sourceHeight);
    const CGFloat rowHeight = sourceHeight * scale;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef canvas = CGBitmapContextCreate(NULL, width, height, 8, width * 4, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!canvas) return nil;
    CGContextSetRGBFillColor(canvas, 0, 0, 0, 1);
    CGContextFillRect(canvas, CGRectMake(0, 0, width, height));
    CGContextSetInterpolationQuality(canvas, kCGInterpolationMedium);
    for (NSInteger row = 0; row < PassportRowCount; ++row) {
        const CGFloat span = _rowCuts[row + 1] - _rowCuts[row];
        CGImageRef slice = CGImageCreateWithImageInRect(image, CGRectMake(_rowCuts[row], 0, span, sourceHeight));
        if (!slice) continue;
        const CGFloat y = height - verticalMargin - (row + 1) * slot + (slot - rowHeight) / 2;
        CGContextDrawImage(canvas, CGRectMake(margin, y, span * scale, rowHeight), slice);
        CGImageRelease(slice);
    }

    NSMutableData *output = [NSMutableData dataWithLength:TOUCHBAR_CAST_COLOR_FRAME_BYTES];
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

- (void)updateImageGeometry {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (_presentation == DFRMirrorPresentationPassport) {
        [self layoutPassportRows];
    } else {
        DFRMirrorView *owner = _frameSource ?: self;
        CGRect segment = [self sourceSegment];
        size_t start = (size_t)llround(segment.origin.x * _frameSize.width);
        size_t end = (size_t)llround(CGRectGetMaxX(segment) * _frameSize.width);
        CompactStrip full = {.spans = {{start, end}}, .count = end > start, .width = end - start};
        _visibleMap = owner->_compactMap.count ? compact_strip_clip(&owner->_compactMap, start, end) : full;
        BOOL vertical = _presentation == DFRMirrorPresentationVertical;
        NSRect fitted = [self fittedImageRect];
        CGSize size = vertical ? CGSizeMake(fitted.size.height, fitted.size.width) : fitted.size;
        _desktopLayer.bounds = CGRectMake(0, 0, size.width, size.height);
        _desktopLayer.position = CGPointMake(NSMidX(fitted), NSMidY(fitted));
        _desktopLayer.transform = vertical ? CATransform3DMakeRotation(-M_PI_2, 0, 0, 1) : CATransform3DIdentity;
        while (_desktopTiles.count < _visibleMap.count) {
            CALayer *tile = [CALayer layer];
            [_desktopLayer addSublayer:tile];
            [_desktopTiles addObject:tile];
        }
        CGFloat x = 0;
        for (NSUInteger i = 0; i < _desktopTiles.count; ++i) {
            CALayer *tile = _desktopTiles[i];
            tile.hidden = i >= _visibleMap.count;
            if (tile.hidden) { tile.contents = nil; continue; }
            CompactStripSpan span = _visibleMap.spans[i];
            CGFloat pixels = span.end - span.start;
            CGFloat width = size.width * pixels / _visibleMap.width;
            tile.contentsRect = CGRectMake(span.start / _frameSize.width, 0, pixels / _frameSize.width, 1);
            tile.frame = CGRectMake(x, 0, width, size.height);
            x += width;
        }
    }
    [CATransaction commit];
}

- (void)layout {
    [super layout];
    [self updateImageGeometry];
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
    _directory = [NSURL fileURLWithFileSystemRepresentation:temporaryPath isDirectory:YES relativeToURL:nil];
    free(temporaryPath);

    // The main style-2 bar created by DFRSetStatus contains the frontmost app
    // and Apple's Control Strip. Allocating a separate simulator can leave it blank.
    // The getter can continue to report virtual status after a previous session
    // ends. The setter changes this client's request, so use the hardware bit.
    _enabledVirtualBar = (_getStatus() & 1) == 0;
    if (_enabledVirtualBar) _setStatus(2);

    _update(@"正在连接系统 Touch Bar", NO);
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4),
                              NSEC_PER_SEC / 30, NSEC_PER_MSEC * 2);
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(_timer, ^{ [weakSelf requestFrame]; });
    dispatch_resume(_timer);
}

- (void)requestFrame {
    if (!_timer) return;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    NSUInteger slot = CaptureSlots;
    for (NSUInteger i = 0; i < CaptureSlots; ++i) {
        if (!_captures[i]) {
            if (slot == CaptureSlots) slot = i;
        } else if (_captures[i].isRunning && now - _captureStartedAt[i] > 1.5) {
            [_captures[i] terminate];
        }
    }
    if (slot == CaptureSlots) return;

    const NSUInteger sequence = ++_captureSequence;
    NSURL *frameURL = [_directory URLByAppendingPathComponent:[NSString stringWithFormat:@"frame-%lu.png", slot]];
    NSTask *task = [NSTask new];
    // Apple's signed capture tool subscribes to the actual TouchBarServer surface.
    task.executableURL = [NSURL fileURLWithPath:@"/usr/sbin/screencapture"];
    task.arguments = @[@"-b", @"-x", @"-t", @"png", frameURL.path];
    task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    __weak typeof(self) weakSelf = self;
    task.terminationHandler = ^(NSTask *finished) {
        id frame = nil;
        if (finished.terminationStatus == 0) {
            CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)frameURL, NULL);
            if (source) {
                NSDictionary *options = @{(__bridge NSString *)kCGImageSourceShouldCacheImmediately: @YES};
                CGImageRef image = CGImageSourceCreateImageAtIndex(source, 0, (__bridge CFDictionaryRef)options);
                if (image && CGImageGetHeight(image) <= 128 &&
                    CGImageGetWidth(image) > 10 * CGImageGetHeight(image)) {
                    frame = (__bridge_transfer id)image;
                } else if (image) {
                    CGImageRelease(image);
                }
                CFRelease(source);
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf finishedCapture:finished slot:slot sequence:sequence frame:frame];
        });
    };
    _captures[slot] = task;
    _captureStartedAt[slot] = now;
    NSError *error = nil;
    if (![task launchAndReturnError:&error]) {
        _captures[slot] = nil;
        NSLog(@"Touch Bar Lab: could not launch system capture: %@", error.localizedDescription);
        [self fail:@"无法启动 macOS Touch Bar 截图工具"];
    }
}

- (void)finishedCapture:(NSTask *)task slot:(NSUInteger)slot sequence:(NSUInteger)sequence frame:(id)frame {
    if (_captures[slot] != task) return;
    _captures[slot] = nil;
    if (sequence <= _lastPresentedSequence) return;
    if (!frame) {
        if (++_consecutiveFailures >= 24) [self fail:@"系统未返回 Touch Bar 画面"];
        return;
    }

    _lastPresentedSequence = sequence;
    _consecutiveFailures = 0;
    CGImageRef image = (__bridge CGImageRef)frame;
    CGSize size = CGSizeMake(CGImageGetWidth(image), CGImageGetHeight(image));
    BOOL geometryChanged = !CGSizeEqualToSize(_frameSize, size);
    DFRMirrorView *partner = _dockPartner;
    if (geometryChanged) { [self endTouch]; [partner endTouch]; }
    _frame = frame;
    _frameSize = size;
    BOOL compactChanged = [self updateCompactMap:image resized:geometryChanged];
    if (_presentation == DFRMirrorPresentationPassport) {
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
        if (geometryChanged || (!_touchDown && now >= _nextRowCheck)) {
            [self updateRowCuts:image];
            _nextRowCheck = now + 1;
            geometryChanged = YES;
        }
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (_presentation == DFRMirrorPresentationPassport) {
        for (CALayer *row in _rowLayers) row.contents = frame;
    }
    if (partner) {
        // Keep a control together when there is a dark separator near the middle.
        // The split stays fixed during a press so pointer coordinates remain stable.
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
        if (geometryChanged || (!_touchDown && !partner->_touchDown && now >= _nextRowCheck)) {
            CGFloat oldSplit = _split;
            [self updateDockSplit];
            _nextRowCheck = now + 1;
            geometryChanged |= oldSplit != _split;
        }
        [partner adoptDockFrame:frame size:size split:_split layoutChanged:compactChanged];
    }
    if (geometryChanged || compactChanged) [self updateImageGeometry];
    _matteFrame = nil;
    [self updateMatteLayers];
    [CATransaction commit];
    if ((geometryChanged || compactChanged) && self.compactLayoutChanged) self.compactLayoutChanged();
    ++_frameCount;
    if (_frameCount == 1) {
        NSLog(@"Touch Bar Lab: received first system Touch Bar frame, virtual=%d", _enabledVirtualBar);
        _update(@"系统 Touch Bar · 实时画面", YES);
    }
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)needsPanelToBecomeKey { return NO; }
- (BOOL)mouseDownCanMoveWindow { return NO; }

- (BOOL)isTouchActive { return _touchDown; }

- (BOOL)supportsVirtualTouchInput {
    DFRMirrorView *owner = _frameSource ?: self;
    return owner->_enabledVirtualBar && owner->_postMouseEvent && owner->_getScreenSize;
}

- (void)postTouchForEvent:(NSEvent *)event {
    if (!self.supportsVirtualTouchInput || !_frame) return;

    DFRMirrorView *owner = _frameSource ?: self;
    CGSize screenSize = owner->_getScreenSize();
    NSPoint location = [self convertPoint:event.locationInWindow fromView:nil];
    if (screenSize.width <= 0 || screenSize.height <= 0) return;
    NSRect fitted = [self fittedImageRect];
    BOOL passport = _presentation == DFRMirrorPresentationPassport;
    if (passport) {
        if (event.type == NSEventTypeLeftMouseDown) {
            if (_touchDown) return;
            _pressedRow = NSNotFound;
            for (NSInteger i = 0; i < PassportRowCount; ++i) {
                if (NSPointInRect(location, _rowLayers[i].frame)) { _pressedRow = i; break; }
            }
        }
        if (_pressedRow == NSNotFound) return;
        fitted = _rowLayers[_pressedRow].frame;
    }
    if (NSIsEmptyRect(fitted)) return;
    if (event.type == NSEventTypeLeftMouseDown) {
        if (_touchDown || !NSPointInRect(location, fitted) || !CGPreflightPostEventAccess()) return;
        _touchDown = YES;
    } else if (!_touchDown) {
        return;
    }

    CGFloat x = MIN(MAX((location.x - NSMinX(fitted)) / NSWidth(fitted), 0), 1);
    CGFloat y = MIN(MAX((location.y - NSMinY(fitted)) / NSHeight(fitted), 0), 1);
    if (passport) {
        CGFloat start = _rowCuts[_pressedRow];
        x = (start + x * (_rowCuts[_pressedRow + 1] - start)) / _frameSize.width;
    } else if (_presentation == DFRMirrorPresentationVertical) {
        CGFloat vertical = compact_strip_source_x(&_visibleMap, (1 - y) * _visibleMap.width) / _frameSize.width;
        y = x;
        x = vertical;
    } else {
        x = compact_strip_source_x(&_visibleMap, x * _visibleMap.width) / _frameSize.width;
    }
    _pressedPoint = CGPointMake(x * screenSize.width, y * screenSize.height);
    owner->_postMouseEvent(event.type, _pressedPoint);
    if (event.type == NSEventTypeLeftMouseUp) _touchDown = NO;
}

- (void)mouseDown:(NSEvent *)event {
    if (self.window.movable && (event.modifierFlags & NSEventModifierFlagOption)) {
        [self.window performWindowDragWithEvent:event];
        return;
    }
    [self postTouchForEvent:event];
}
- (void)mouseDragged:(NSEvent *)event { [self postTouchForEvent:event]; }
- (void)mouseUp:(NSEvent *)event { [self postTouchForEvent:event]; }

- (void)fail:(NSString *)message {
    NSLog(@"Touch Bar Lab: %@", message);
    void (^callback)(NSString *, BOOL) = _update;
    [self stop];
    if (callback) callback(message, NO);
}

- (void)endTouch {
    if (_touchDown) {
        DFRMirrorView *owner = _frameSource ?: self;
        if (owner->_postMouseEvent) owner->_postMouseEvent(NSEventTypeLeftMouseUp, _pressedPoint);
        _touchDown = NO;
    }
}

- (void)stopCapture {
    [_dockPartner endTouch];
    [self endTouch];
    if (_timer) {
        dispatch_source_cancel(_timer);
        _timer = nil;
    }
    for (NSUInteger slot = 0; slot < CaptureSlots; ++slot) {
        if (_captures[slot].isRunning) [_captures[slot] terminate];
        _captures[slot] = nil;
    }
    if (_directory) {
        [[NSFileManager defaultManager] removeItemAtURL:_directory error:NULL];
        _directory = nil;
    }
    if (_enabledVirtualBar) {
        _setStatus(0);
        _enabledVirtualBar = NO;
    }
}

- (void)clearFrame {
    _frame = nil;
    _matteFrame = nil;
    _compactMap = (CompactStrip){0};
    _candidateMap = (CompactStrip){0};
    _visibleMap = (CompactStrip){0};
    for (CALayer *tile in _desktopTiles) tile.contents = nil;
    for (CALayer *row in _rowLayers) row.contents = nil;
    _frameSize = CGSizeZero;
}

- (void)stop {
    [self stopCapture];
    [self clearFrame];
    [_dockPartner clearFrame];
    _consecutiveFailures = 0;
    _frameCount = 0;
    _update = nil;
}

- (void)dealloc {
    [self stopCapture];
}
@end
