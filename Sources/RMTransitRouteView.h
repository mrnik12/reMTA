#import "RMTransitMap.h"
#import <UIKit/UIKit.h>
@class RMBusRoute;

@interface RMTransitRouteView : UIView
@property (nonatomic, strong) RMTransitLine *line;
@property (nonatomic) BOOL busMode;
@property (nonatomic, strong) RMBusRoute *busRoute;
@property (nonatomic, readonly) BOOL usesStreetMasks;
- (void)showStreetMask:(NSData *)pixels width:(NSUInteger)width height:(NSUInteger)height
               mapRect:(MKMapRect)mapRect buildings:(BOOL)buildings opacity:(CGFloat)opacity;
- (void)purgeStreetTexture;
- (void)showViewport:(MKMapRect)viewport scale:(double)scale;
@end
