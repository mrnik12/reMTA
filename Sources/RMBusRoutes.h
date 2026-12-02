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
@property (nonatomic, copy) NSDictionary *focusedDirection;
- (NSArray *)routeDirections;
@end

@class UIImage;
UIImage *RMBusRouteBadgeImage(RMBusRoute *route);
NSArray *RMBusRoutes(void);
NSString *RMBusTravelDirection(RMBusRoute *route, NSDictionary *group, NSString *stopID);
NSArray *RMBusNearbyStops(MKMapRect area);
NSArray *RMBusNearbyStopsIncluding(MKMapRect area, NSSet *stopIDs);
NSData *RMBusMapPoints(void);
NSArray *RMBusMapRoutesInDrawOrder(void);
RMBusMapRange RMBusMapColorRange(NSUInteger color);
RMBusMapRange RMBusMapRouteRange(RMBusRoute *route);
MKMapRect RMBusMapBounds(void);
NSArray *RMBusMapRoutesNear(MKMapPoint point, double radius);
void RMBusMapColor(NSUInteger index, float rgb[3]);
