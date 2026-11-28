#import <Foundation/Foundation.h>

@class RMSubwayStation;
@class RMSubwayTrip;
@class RMSubwayJourney;

extern const NSTimeInterval RMLiveArrivalGrace;

@interface RMLiveSubwayFeed : NSObject

@property (nonatomic, readonly) NSTimeInterval timestamp;
@property (nonatomic, readonly) NSTimeInterval expiresAt;
@property (nonatomic, copy, readonly) NSArray *arrivals;

// Completion runs on the main queue. A nil feed means the request or validation failed.
+ (void)loadFeedNamed:(NSString *)name station:(RMSubwayStation *)station
           completion:(void (^)(RMLiveSubwayFeed *feed))completion;
+ (void)loadJourneyForTrip:(RMSubwayTrip *)trip useSnapshot:(BOOL)useSnapshot
                 completion:(void (^)(RMSubwayJourney *journey))completion;

@end
