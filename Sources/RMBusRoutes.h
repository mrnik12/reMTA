#import <MapKit/MapKit.h>

enum { RMBusMapColorCount = 8 };

typedef struct {
    NSUInteger first;
    NSUInteger count;
    MKMapRect bounds;
} RMBusMapRange;

@interface RMBusRoute : NSObject
@property (nonatomic, copy, readonly) NSString *routeID;
@property (nonatomic, copy, readonly) NSString *code;
@property (nonatomic, copy, readonly) NSString *name;
@property (nonatomic, copy, readonly) NSString *searchText;
@property (nonatomic, readonly) NSUInteger mapIndex;
@property (nonatomic, readonly) NSUInteger mapColor;
@property (nonatomic, readonly) NSUInteger badgeColor;
@property (nonatomic, readonly) NSUInteger badgeTextColor;
- (NSArray *)stopGroups;
@end

@interface RMBusMapStop : MKPointAnnotation
@property (nonatomic, copy) NSArray *stop;
- (NSArray *)routeDirections;
@end

NSArray *RMBusRoutes(void);
NSArray *RMBusNearbyStops(MKMapRect area);
NSData *RMBusMapPoints(void);
NSArray *RMBusMapRoutesInDrawOrder(void);
RMBusMapRange RMBusMapColorRange(NSUInteger color);
RMBusMapRange RMBusMapRouteRange(RMBusRoute *route);
MKMapRect RMBusMapBounds(void);
NSArray *RMBusMapRoutesNear(MKMapPoint point, double radius);
void RMBusMapColor(NSUInteger index, float rgb[3]);
