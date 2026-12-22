#import <MapKit/MapKit.h>

@class RMSubwayStation;
@class RMTransitLine;
@class RMTransitMapView;
@class RMBusRoute;

@protocol RMTransitMapViewDelegate <NSObject>

- (void)transitMapViewWillInteract:(RMTransitMapView *)mapView;
- (void)transitMapViewDidMove:(RMTransitMapView *)mapView;
- (void)transitMapView:(RMTransitMapView *)mapView didSelectStation:(MKPointAnnotation *)station;
- (void)transitMapView:(RMTransitMapView *)mapView openStation:(MKPointAnnotation *)station;

@optional
- (BOOL)transitMapView:(RMTransitMapView *)mapView presentStation:(MKPointAnnotation *)station
           fromPinRect:(CGRect)pinRect;
- (void)transitMapView:(RMTransitMapView *)mapView didTapBusRoutes:(NSArray *)routes;

@end

@interface RMTransitMapView : UIView

@property (nonatomic, weak) id<RMTransitMapViewDelegate> delegate;
@property (nonatomic, strong) RMTransitLine *line;
@property (nonatomic, strong) RMBusRoute *busRoute;
@property (nonatomic, copy) NSArray *stationCandidates;
@property (nonatomic) CGFloat exposedHeight;

- (void)showUserLocation:(CLLocationCoordinate2D)coordinate;
- (instancetype)initWithFrame:(CGRect)frame busMode:(BOOL)busMode;
- (void)discardCachedMapDetails;
- (CLLocationCoordinate2D)coordinateAtPoint:(CGPoint)point;
- (MKMapRect)nearbyBusStopMapRect;
- (void)fitMapRect:(MKMapRect)area edgePadding:(UIEdgeInsets)padding;
- (void)layoutForTabletWithFrame:(CGRect)frame exposedHeight:(CGFloat)height;

@end
