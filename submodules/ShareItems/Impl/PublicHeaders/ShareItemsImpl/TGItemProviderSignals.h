#import <Foundation/Foundation.h>
// MARK: NAGRAM
#import <CoreGraphics/CoreGraphics.h>

@class MTSignal;

@interface TGItemProviderSignals : NSObject

+ (NSArray<MTSignal *> *)itemSignalsForInputItems:(NSArray *)inputItems;
+ (NSData *)audioWaveform:(NSURL *)url;
// MARK: NAGRAM — Shared photos follow the HD choice made in the attachment picker.
+ (CGFloat)photoMaxPixelSizeForHD:(BOOL)hd NS_SWIFT_NAME(photoMaxPixelSize(hd:));

@end
