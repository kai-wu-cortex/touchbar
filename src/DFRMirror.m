#import "DFRMirror.h"
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>

typedef int (*DFRStatusGetter)(void);
typedef void (*DFRStatusSetter)(int);
typedef CGSize (*DFRScreenSizeGetter)(void);
typedef void (*DFRMouseEventPoster)(NSEventType, CGPoint);

enum { PassportRowCount = 6 };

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

@implementation DFRMirrorView {
    DFRStatusGetter _getStatus;
    DFRStatusSetter _setStatus;
    DFRScreenSizeGetter _getScreenSize;
    DFRMouseEventPoster _postMouseEvent;
    CALayer *_imageLayer;
    CALayer *_matteLayer;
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
    NSTask *_capture;
    NSURL *_directory;
    NSURL *_frameURL;
    NSUInteger _consecutiveFailures;
    NSUInteger _frameCount;
    NSTimeInterval _captureStartedAt;
    void (^_update)(NSString *, BOOL);
}

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _split = 0.5;
        self.wantsLayer = YES;
        self.layer.backgroundColor = NSColor.blackColor.CGColor;
        _imageLayer = [CALayer layer];
        [self.layer addSublayer:_imageLayer];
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
    _imageLayer.hidden = passport || _removesBlackBackground;
    _matteLayer.hidden = passport || !_removesBlackBackground;
    for (CALayer *row in _rowLayers) {
        row.hidden = !passport;
        row.contents = passport ? _imageLayer.contents : nil;
    }
    _nextRowCheck = 0;
    if (passport && _imageLayer.contents) [self updateRowCuts:(__bridge CGImageRef)_imageLayer.contents];
    [self updateImageGeometry];
}

- (BOOL)removesBlackBackground { return _removesBlackBackground; }

- (void)setRemovesBlackBackground:(BOOL)enabled {
    if (_removesBlackBackground == enabled) return;
    _removesBlackBackground = enabled;
    if (enabled && !_matteLayer) {
        _matteLayer = [CALayer layer];
        [self.layer addSublayer:_matteLayer];
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.layer.backgroundColor = enabled ? NSColor.clearColor.CGColor : NSColor.blackColor.CGColor;
    const BOOL passport = _presentation == DFRMirrorPresentationPassport;
    _imageLayer.hidden = passport || enabled;
    _matteLayer.hidden = passport || !enabled;
    [self updateImageGeometry];
    DFRMirrorView *owner = _frameSource ?: self;
    [owner updateMatteLayers];
    [CATransaction commit];
}

- (void)updateMatteLayers {
    DFRMirrorView *partner = _dockPartner;
    const BOOL partnerNeedsMatte = partner && partner->_removesBlackBackground;
    id frame = _imageLayer.contents;
    if (frame && !_matteFrame && (_removesBlackBackground || partnerNeedsMatte)) {
        _matteFrame = (__bridge_transfer id)copyWithoutBackdrop((__bridge CGImageRef)frame);
    }
    // Both crops reuse a single matte. USB and hit testing still read the raw frame.
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _matteLayer.contents = _removesBlackBackground ? (_matteFrame ?: frame) : nil;
    if (partner) partner->_matteLayer.contents = partnerNeedsMatte ? (_matteFrame ?: frame) : nil;
    [CATransaction commit];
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
        [partner adoptDockFrame:_imageLayer.contents size:_frameSize split:_split];
        [self updateMatteLayers];
    }
    [self updateImageGeometry];
}

- (CGRect)sourceSegment {
    if (_presentation == DFRMirrorPresentationDockLeft) return CGRectMake(0, 0, _split, 1);
    if (_presentation == DFRMirrorPresentationDockRight) return CGRectMake(_split, 0, 1 - _split, 1);
    return CGRectMake(0, 0, 1, 1);
}

- (void)adoptDockFrame:(id)frame size:(CGSize)size split:(CGFloat)split {
    BOOL changed = !CGSizeEqualToSize(_frameSize, size) || _split != split;
    _frameSize = size;
    _split = split;
    if (changed) [self updateImageGeometry];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _imageLayer.contents = frame;
    [CATransaction commit];
}

- (void)updateDockSplit {
    CGImageRef image = (__bridge CGImageRef)_imageLayer.contents;
    if (!image || _frameSize.width < PassportRowCount) return;
    [self updateRowCuts:image];
    _split = _rowCuts[PassportRowCount / 2] / _frameSize.width;
}

- (NSRect)fittedImageRect {
    BOOL vertical = _presentation == DFRMirrorPresentationVertical;
    CGSize size = vertical ? CGSizeMake(_frameSize.height, _frameSize.width)
                           : CGSizeMake(_frameSize.width * [self sourceSegment].size.width, _frameSize.height);
    if (size.width <= 0 || size.height <= 0) return NSZeroRect;
    CGFloat scale = MIN(NSWidth(self.bounds) / size.width, NSHeight(self.bounds) / size.height);
    CGSize fitted = CGSizeMake(size.width * scale, size.height * scale);
    return NSMakeRect(NSMidX(self.bounds) - fitted.width / 2, NSMidY(self.bounds) - fitted.height / 2,
                      fitted.width, fitted.height);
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
    CGImageRef image = (__bridge CGImageRef)_imageLayer.contents;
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
        BOOL vertical = _presentation == DFRMirrorPresentationVertical;
        NSRect fitted = [self fittedImageRect];
        CGSize size = vertical ? CGSizeMake(fitted.size.height, fitted.size.width) : fitted.size;
        _imageLayer.contentsRect = [self sourceSegment];
        _imageLayer.bounds = CGRectMake(0, 0, size.width, size.height);
        _imageLayer.position = CGPointMake(NSMidX(fitted), NSMidY(fitted));
        _imageLayer.transform = vertical ? CATransform3DMakeRotation(-M_PI_2, 0, 0, 1) : CATransform3DIdentity;
        _matteLayer.contentsRect = _imageLayer.contentsRect;
        _matteLayer.bounds = _imageLayer.bounds;
        _matteLayer.position = _imageLayer.position;
        _matteLayer.transform = _imageLayer.transform;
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
    _frameURL = [_directory URLByAppendingPathComponent:@"frame.png"];

    // The main style-2 bar created by DFRSetStatus contains the frontmost app
    // and Apple's Control Strip. Allocating a separate simulator can leave it blank.
    // The getter can continue to report virtual status after a previous session
    // ends. The setter changes this client's request, so use the hardware bit.
    _enabledVirtualBar = (_getStatus() & 1) == 0;
    if (_enabledVirtualBar) _setStatus(2);

    _update(@"正在连接系统 Touch Bar", NO);
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4),
                              NSEC_PER_SEC / 15, NSEC_PER_MSEC * 4);
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(_timer, ^{ [weakSelf requestFrame]; });
    dispatch_resume(_timer);
}

- (void)requestFrame {
    if (!_timer) return;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (_capture) {
        if (_capture.isRunning && now - _captureStartedAt > 1.5) [_capture terminate];
        return;
    }

    NSURL *frameURL = _frameURL;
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
                CGImageRef image = CGImageSourceCreateImageAtIndex(source, 0, NULL);
                if (image && CGImageGetHeight(image) <= 128 &&
                    CGImageGetWidth(image) > 10 * CGImageGetHeight(image)) {
                    frame = (__bridge_transfer id)image;
                } else if (image) {
                    CGImageRelease(image);
                }
                CFRelease(source);
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf finishedCapture:finished frame:frame]; });
    };
    _capture = task;
    _captureStartedAt = now;
    NSError *error = nil;
    if (![task launchAndReturnError:&error]) {
        _capture = nil;
        NSLog(@"Touch Bar Lab: could not launch system capture: %@", error.localizedDescription);
        [self fail:@"无法启动 macOS Touch Bar 截图工具"];
    }
}

- (void)finishedCapture:(NSTask *)task frame:(id)frame {
    if (_capture != task) return;
    _capture = nil;
    if (!frame) {
        if (++_consecutiveFailures >= 24) [self fail:@"系统未返回 Touch Bar 画面"];
        return;
    }

    _consecutiveFailures = 0;
    CGImageRef image = (__bridge CGImageRef)frame;
    CGSize size = CGSizeMake(CGImageGetWidth(image), CGImageGetHeight(image));
    BOOL geometryChanged = !CGSizeEqualToSize(_frameSize, size);
    _frameSize = size;
    if (_presentation == DFRMirrorPresentationPassport) {
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
        if (geometryChanged || (!_touchDown && now >= _nextRowCheck)) {
            [self updateRowCuts:image];
            _nextRowCheck = now + 1;
            geometryChanged = YES;
        }
    }
    if (geometryChanged) [self updateImageGeometry];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _imageLayer.contents = frame;
    if (_presentation == DFRMirrorPresentationPassport) {
        for (CALayer *row in _rowLayers) row.contents = frame;
    }
    [CATransaction commit];
    DFRMirrorView *partner = _dockPartner;
    if (partner) {
        // Keep a control together when there is a dark separator near the middle.
        // The split stays fixed during a press so pointer coordinates remain stable.
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
        if (geometryChanged || (!_touchDown && !partner->_touchDown && now >= _nextRowCheck)) {
            [self updateDockSplit];
            _nextRowCheck = now + 1;
            [self updateImageGeometry];
        }
        [partner adoptDockFrame:frame size:size split:_split];
    }
    _matteFrame = nil;
    [self updateMatteLayers];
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
    if (!self.supportsVirtualTouchInput || !_imageLayer.contents) return;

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
    } else {
        CGRect segment = [self sourceSegment];
        x = segment.origin.x + x * segment.size.width;
    }
    _pressedPoint = _presentation == DFRMirrorPresentationVertical
        ? CGPointMake((1 - y) * screenSize.width, x * screenSize.height)
        : CGPointMake(x * screenSize.width, y * screenSize.height);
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
    if (_capture.isRunning) [_capture terminate];
    _capture = nil;
    if (_directory) {
        [[NSFileManager defaultManager] removeItemAtURL:_directory error:NULL];
        _directory = nil;
        _frameURL = nil;
    }
    if (_enabledVirtualBar) {
        _setStatus(0);
        _enabledVirtualBar = NO;
    }
}

- (void)clearFrame {
    _imageLayer.contents = nil;
    _matteLayer.contents = nil;
    _matteFrame = nil;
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
