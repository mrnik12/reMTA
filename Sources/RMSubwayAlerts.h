#import <Foundation/Foundation.h>

@class RMSubwayStation;

@interface RMSubwayAlert : NSObject

@property (nonatomic, copy, readonly) NSString *category;
@property (nonatomic, copy, readonly) NSString *headline;
@property (nonatomic, copy, readonly) NSString *details;
@property (nonatomic, copy, readonly) NSString *schedule;
@property (nonatomic, readonly) NSTimeInterval postedAt;
@property (nonatomic, readonly) NSTimeInterval updatedAt;

@end

@interface RMSubwayAlerts : NSObject

// Completion runs on the main thread. A nil result indicates the feed is unavailable.
+ (void)loadForStation:(RMSubwayStation *)station completion:(void (^)(NSDictionary *alertsByLine))completion;
// The keys are GTFS route IDs, including separate shuttle and express services.
+ (void)loadByRouteWithCompletion:(void (^)(NSDictionary *alertsByRoute))completion;
+ (void)loadBusByRouteWithCompletion:(void (^)(NSDictionary *alertsByRoute))completion;

@end
