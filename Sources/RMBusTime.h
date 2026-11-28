#import <Foundation/Foundation.h>

typedef NS_ENUM(NSUInteger, RMBusTimeResult) {
    RMBusTimeAvailable,
    RMBusTimeNeedsKey,
    RMBusTimeKeyRejected,
    RMBusTimeUnavailable
};

@interface RMBusArrival : NSObject
@property (nonatomic, copy, readonly) NSString *destination;
@property (nonatomic, copy, readonly) NSString *distance;
@property (nonatomic, readonly) NSTimeInterval secondsAtReceipt;
@end

NSString *RMBusTimeKey(void);
BOOL RMSaveBusTimeKey(NSString *key);
BOOL RMBusTimeUsesSharedService(void);
NSString *RMBusArrivalTimeText(RMBusArrival *arrival, NSTimeInterval elapsed);
void RMLoadBusArrivals(NSString *stopID, NSString *routeID, NSString *direction,
                      void (^completion)(RMBusTimeResult result, NSArray *arrivals));
