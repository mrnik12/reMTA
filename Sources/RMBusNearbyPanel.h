#import <MapKit/MapKit.h>

@class RMBusMapStop;
@class RMBusRoute;

@interface RMBusNearbyPanel : UIView
@property (nonatomic, getter=isActive) BOOL active;
@property (nonatomic, getter=isMapMoving) BOOL mapMoving;
@property (nonatomic, strong) RMBusRoute *focusedRoute;
@property (nonatomic, readonly, getter=isResizing) BOOL resizing;
@property (nonatomic, copy) void (^heightChanged)(CGFloat height, BOOL settled);
@property (nonatomic, copy) void (^openArrivals)(RMBusMapStop *stop, NSDictionary *direction);
- (CGFloat)layoutInContainerSize:(CGSize)size;
- (void)showNearCoordinate:(CLLocationCoordinate2D)coordinate;
@end
