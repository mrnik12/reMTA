#import <MapKit/MapKit.h>

@interface RMSubwayTrip : NSObject

@property (nonatomic, copy, readonly) NSString *routeID;
@property (nonatomic, copy, readonly) NSString *tripID;
@property (nonatomic, copy, readonly) NSString *serviceDate;
@property (nonatomic, copy, readonly) NSString *feedName;
@property (nonatomic, strong, readonly) NSData *feedData;
@property (nonatomic, copy, readonly) NSString *line;

- (instancetype)initWithRouteID:(NSString *)routeID tripID:(NSString *)tripID serviceDate:(NSString *)serviceDate
                       feedName:(NSString *)feedName feedData:(NSData *)feedData;

@end

@interface RMSubwayArrival : NSObject

@property (nonatomic, copy, readonly) NSString *line;
@property (nonatomic, copy, readonly) NSString *destination;
@property (nonatomic, readonly) NSUInteger direction;
@property (nonatomic, readonly) NSTimeInterval time;
@property (nonatomic, strong, readonly) RMSubwayTrip *trip;

- (instancetype)initWithTrip:(RMSubwayTrip *)trip destination:(NSString *)destination
                   direction:(NSUInteger)direction time:(NSTimeInterval)time;

@end

@interface RMSubwayStation : MKPointAnnotation

@property (nonatomic, copy, readonly) NSString *complexID;
@property (nonatomic, copy, readonly) NSArray *lines;
@property (nonatomic, copy, readonly) NSArray *directionTitles;
@property (nonatomic, copy, readonly) NSDictionary *platformDirections;
@property (nonatomic, copy, readonly) NSArray *feedNames;
@property (nonatomic, copy, readonly) NSString *borough;
@property (nonatomic, copy, readonly) NSString *searchText;

@end

NSArray *RMSubwayStations(void);
BOOL RMSubwayStationContainsStop(RMSubwayStation *station, NSString *stopID);
NSString *RMSubwayStopName(NSString *stopID);
NSArray *RMSubwayTripPatterns(NSString *routeID);
NSArray *RMSubwayTransferLines(NSString *stopID, NSString *line, BOOL streetTransfer);
NSString *RMStationSearchText(NSString *text);
