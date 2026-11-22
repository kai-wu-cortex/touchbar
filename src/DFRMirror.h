#import <AppKit/AppKit.h>
#import "touchbar_cast.h"

NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, DFRMirrorPresentation) {
    DFRMirrorPresentationHorizontal,
    DFRMirrorPresentationVertical,
    DFRMirrorPresentationPassport,
    DFRMirrorPresentationDockLeft,
    DFRMirrorPresentationDockRight,
};

@interface DFRMirrorView : NSView
@property (nonatomic, readonly) BOOL supportsVirtualTouchInput;
@property (nonatomic, readonly, getter=isTouchActive) BOOL touchActive;
@property (nonatomic) DFRMirrorPresentation presentation;
@property (nonatomic) BOOL removesBlackBackground;
@property (nonatomic, readonly) CGFloat compactLengthRatio;
@property (nonatomic, copy, nullable) void (^compactLayoutChanged)(void);
- (void)startWithUpdate:(void (^)(NSString *message, BOOL hasFrame))update;
- (void)stop;
- (void)setDockPartner:(nullable DFRMirrorView *)partner;
- (nullable NSData *)passportCastFrame;
- (nullable NSData *)passportColorCastFrame;
@end
NS_ASSUME_NONNULL_END
