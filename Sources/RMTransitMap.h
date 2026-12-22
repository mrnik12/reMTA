#import <MapKit/MapKit.h>

@interface RMTransitLine : NSObject

@property (nonatomic, copy, readonly) NSString *routeID;
@property (nonatomic, copy, readonly) NSString *name;
@property (nonatomic, copy, readonly) NSString *bullet;
@property (nonatomic, copy, readonly) NSSet *stationIDs;
@property (nonatomic, readonly) NSUInteger colorIndex;

@end

NSArray *RMTransitLines(void);
MKMapRect RMTransitMapBounds(RMTransitLine *line);
typedef struct {
    float point[2], direction[2], shape[4];
    uint8_t color[4];
} RMTransitVertex;
MKMapPoint RMTransitMeshOrigin(void);
CGFloat RMTransitLaneSpacing(double scale);
CGFloat RMTransitStrokeWidth(double scale);
NSData *RMBuildTransitMesh(RMTransitLine *line, BOOL detailed);
void RMDrawTransitShoreline(MKMapRect viewport, double zoomScale, CGContextRef context);
void RMDrawStreetLayer(MKMapRect viewport, double scale, BOOL buildings, CGContextRef context);
void RMDrawStreetContext(MKMapRect viewport, double zoomScale, CGContextRef context);
void RMDrawTransitMap(RMTransitLine *line, MKMapRect viewport, double zoomScale, CGContextRef context);
