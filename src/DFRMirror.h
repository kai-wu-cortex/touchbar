#import <AppKit/AppKit.h>
#import "touchbar_cast.h"
#import "CompactStrip.h"

NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, DFRMirrorPresentation) {
    DFRMirrorPresentationHorizontal,
    DFRMirrorPresentationVertical,
    DFRMirrorPresentationPassport,
    DFRMirrorPresentationDock,
};

typedef struct {
    CGFloat referenceWidth;
    CGFloat contentWidth;
    CGFloat buttonScale;
    CGFloat buttonSpacing;
    CGFloat buttonPlateScale;
    CGFloat buttonPlateWidthLimit;
    bool stylesButtonPlates;
} DFRVerticalStyle;

typedef NS_ENUM(NSInteger, DFRWideTouchPhase) {
    DFRWideTouchPhaseBegan,
    DFRWideTouchPhaseMoved,
    DFRWideTouchPhaseEnded,
    DFRWideTouchPhaseCancelled,
};

@interface DFRWideCastFrame : NSObject
@property (nonatomic, readonly) NSData *pixels;
- (BOOL)hasSameLayoutAsFrame:(DFRWideCastFrame *)frame NS_SWIFT_NAME(hasSameLayout(as:));
- (instancetype)init NS_UNAVAILABLE;
@end

@interface DFRMirrorView : NSView
@property (nonatomic, readonly) BOOL supportsVirtualTouchInput;
@property (nonatomic, readonly, getter=isTouchActive) BOOL touchActive;
@property (nonatomic) DFRMirrorPresentation presentation;
@property (nonatomic) BOOL removesBlackBackground;
@property (nonatomic) BOOL usesGlassButtonPlates;
@property (nonatomic, readonly) NSUInteger buttonPlateRevision;
@property (nonatomic, readonly) BOOL hasButtonPlates;
@property (nonatomic, copy, nullable) void (^buttonPlatesChanged)(void);
@property (nonatomic, readonly) CGFloat compactLengthRatio;
@property (nonatomic, readonly) NSUInteger compactPixelWidth;
@property (nonatomic, readonly) NSUInteger framePixelWidth;
@property (nonatomic, readonly) NSUInteger dockPickerCloseEnd;
@property (nonatomic) NSRange dockSourceRange;
@property (nonatomic, weak, nullable) DFRMirrorView *dockHeightPeer;
@property (nonatomic) BOOL scrollsWideDockContent;
@property (nonatomic) CGFloat dockButtonSpacing;
@property (nonatomic) DFRVerticalStyle verticalStyle;
@property (nonatomic, readonly) CGFloat preferredVerticalHeight;
@property (nonatomic, readonly) NSSize verticalButtonCanvasSize;
- (NSRect)verticalButtonCanvasRectForSize:(NSSize)size NS_SWIFT_NAME(verticalButtonCanvasRect(for:));
@property (nonatomic, readonly) CGFloat verticalWidthMultiplier;
@property (nonatomic, readonly) NSUInteger dockButtonGapCount;
@property (nonatomic, copy, nullable) void (^compactLayoutChanged)(void);
@property (nonatomic, copy, nullable) void (^nativeContentChanged)(void);
- (void)startWithUpdate:(void (^)(NSString *message, BOOL hasFrame))update;
- (void)requestInteractiveRefresh;
- (void)stop;
- (void)shutdown;
- (void)setDockOverlays:(NSArray<DFRMirrorView *> *)overlays;
- (void)setDockRanges:(NSRange)first second:(NSRange)second third:(NSRange)third;
- (NSUInteger)compactWidthInDockRange:(NSRange)range NS_SWIFT_NAME(compactWidth(inDockRange:));
- (DockStripSplit)dockSplitForLeftCapacity:(NSUInteger)leftCapacity rightCapacity:(NSUInteger)rightCapacity;
- (CompactStripSpan)balancedDockTransfer:(DockStripBalance)layout;
- (NSArray<NSValue *> *)dockButtonRectsForSize:(NSSize)size NS_SWIFT_NAME(dockButtonRects(for:));
- (NSArray<NSValue *> *)verticalButtonRectsForSize:(NSSize)size NS_SWIFT_NAME(verticalButtonRects(for:));
- (NSArray<NSValue *> *)buttonPlateRectsForSize:(NSSize)size NS_SWIFT_NAME(buttonPlateRects(for:));
- (nullable NSData *)passportCastFrame;
- (nullable NSData *)passportColorCastFrame;
- (nullable NSData *)passportWideCastFrame;
- (nullable DFRWideCastFrame *)passportWideCastSnapshot;
- (void)postWideTouch:(DFRWideTouchPhase)phase at:(CGPoint)point frame:(nullable DFRWideCastFrame *)frame;
@end
NS_ASSUME_NONNULL_END
